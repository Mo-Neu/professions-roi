#!/usr/bin/env node
// Generates Data/Recipes.lua from DB2 CSV exports of the WoW Forever client.
// Usage: node tools/gen-recipes.js <csv-dir> [build]
// <csv-dir> holds SkillLine.csv, SkillLine.deDE.csv, SkillLineAbility.csv, SpellEffect.csv,
// SpellReagents.csv, ItemEffect.csv, ItemXItemEffect.csv and ItemSparse.csv, e.g. from
// https://wago.tools/db2/<Table>/csv?build=<build> (add &locale=deDE for SkillLine.deDE.csv).
"use strict";

const fs = require("fs");
const path = require("path");

const CREATE_ITEM = 24;          // SpellEffect.Effect
const LEARN_SPELL_TRIGGER = 6;   // ItemEffect.TriggerType
const PROFESSION_CATEGORIES = new Set([9, 11]); // SkillLine.CategoryID: secondary, professions

const dir = process.argv[2];
const build = process.argv[3] || "1.60.1.71139";
if (!dir) {
  console.error("usage: node tools/gen-recipes.js <csv-dir> [build]");
  process.exit(1);
}
const outFile = path.join(__dirname, "..", "Data", "Recipes.lua");

// RFC 4180 CSV -> array of objects keyed by header.
function readCsv(name) {
  const text = fs.readFileSync(path.join(dir, name), "utf8").replace(/^﻿/, "");
  const rows = [];
  let row = [], cur = "", quoted = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (quoted) {
      if (c === '"') {
        if (text[i + 1] === '"') { cur += '"'; i++; } else quoted = false;
      } else cur += c;
    } else if (c === '"') quoted = true;
    else if (c === ",") { row.push(cur); cur = ""; }
    else if (c === "\n") { row.push(cur.replace(/\r$/, "")); rows.push(row); row = []; cur = ""; }
    else cur += c;
  }
  if (cur !== "" || row.length) { row.push(cur); rows.push(row); }
  const header = rows.shift();
  return rows.filter((r) => r.length > 1).map((r) => Object.fromEntries(header.map((k, i) => [k, r[i]])));
}

const num = (v) => Number(v) || 0;

// Professions: top-level skill lines of the profession categories.
const professions = new Map();
for (const s of readCsv("SkillLine.csv")) {
  if (num(s.ParentSkillLineID) !== 0 || !PROFESSION_CATEGORIES.has(num(s.CategoryID))) continue;
  if (/\[DNT\]/.test(s.DisplayName_lang)) continue;
  professions.set(num(s.ID), { enUS: s.DisplayName_lang, deDE: s.DisplayName_lang });
}
for (const s of readCsv("SkillLine.deDE.csv")) {
  const p = professions.get(num(s.ID));
  if (p && s.DisplayName_lang) p.deDE = s.DisplayName_lang;
}

// Created item per spell (first CREATE_ITEM effect, base difficulty).
const creates = new Map();
for (const e of readCsv("SpellEffect.csv")) {
  if (num(e.Effect) !== CREATE_ITEM || num(e.DifficultyID) !== 0 || num(e.EffectItemType) <= 0) continue;
  const spell = num(e.SpellID);
  const prev = creates.get(spell);
  if (prev && prev.index <= num(e.EffectIndex)) continue;
  const qty = Math.max(1, Math.round(num(e.EffectBasePointsF)));
  creates.set(spell, { index: num(e.EffectIndex), item: num(e.EffectItemType), qty });
}

const reagents = new Map();
for (const r of readCsv("SpellReagents.csv")) {
  const spell = num(r.SpellID);
  if (reagents.has(spell)) continue;
  const list = [];
  for (let i = 0; i < 8; i++) {
    const item = num(r["Reagent_" + i]), count = num(r["ReagentCount_" + i]);
    if (item > 0 && count > 0) list.push(item, count);
  }
  reagents.set(spell, list);
}

// Recipe items: ItemEffect (learn spell) <- ItemXItemEffect -> item; keep the lowest required skill.
const teachingEffects = new Map();
for (const e of readCsv("ItemEffect.csv")) {
  if (num(e.TriggerType) === LEARN_SPELL_TRIGGER && num(e.SpellID) > 0) teachingEffects.set(num(e.ID), num(e.SpellID));
}
const itemSkill = new Map();
for (const it of readCsv("ItemSparse.csv")) itemSkill.set(num(it.ID), num(it.RequiredSkillRank));
const teachers = new Map(); // spell -> { item, skill }
for (const x of readCsv("ItemXItemEffect.csv")) {
  const spell = teachingEffects.get(num(x.ItemEffectID));
  const item = num(x.ItemID);
  if (!spell || !itemSkill.has(item)) continue;
  const skill = itemSkill.get(item);
  const prev = teachers.get(spell);
  if (!prev || skill < prev.skill || (skill === prev.skill && item < prev.item)) teachers.set(spell, { item, skill });
}

const recipes = new Map();
for (const a of readCsv("SkillLineAbility.csv")) {
  const spell = num(a.Spell), line = num(a.SkillLine);
  if (!professions.has(line) || recipes.has(spell)) continue;
  const made = creates.get(spell);
  if (!made) continue;
  const teacher = teachers.get(spell);
  const rec = { p: line, src: teacher ? "item" : "trainer", out: made.item, q: made.qty, r: reagents.get(spell) || [] };
  // Trainer requirements are server-side; omit unless the data names one.
  const minRank = num(a.MinSkillLineRank);
  if (teacher && teacher.skill > 0) rec.skill = teacher.skill;
  else if (minRank > 1 || num(a.AcquireMethod) === 1) rec.skill = Math.max(1, minRank);
  if (teacher) rec.item = teacher.item;
  recipes.set(spell, rec);
}

// Drop professions without recipes.
const used = new Set([...recipes.values()].map((r) => r.p));
const luaStr = (s) => '"' + String(s).replace(/\\/g, "\\\\").replace(/"/g, '\\"') + '"';

const lines = [];
lines.push("-- Generated by tools/gen-recipes.js from WoW Forever client data, build " + build + ". Do not edit.");
lines.push("local _, ns = ...");
lines.push("");
lines.push("ns.RecipeData = {");
lines.push("  build = " + luaStr(build) + ",");
lines.push("  professions = {");
for (const id of [...professions.keys()].sort((a, b) => a - b)) {
  if (!used.has(id)) continue;
  const p = professions.get(id);
  lines.push(`    [${id}] = { enUS = ${luaStr(p.enUS)}, deDE = ${luaStr(p.deDE)} },`);
}
lines.push("  },");
lines.push("  recipes = {");
for (const spell of [...recipes.keys()].sort((a, b) => a - b)) {
  const r = recipes.get(spell);
  const parts = [`p = ${r.p}`];
  if (r.skill) parts.push(`skill = ${r.skill}`);
  parts.push(`src = ${luaStr(r.src)}`);
  if (r.item) parts.push(`item = ${r.item}`);
  parts.push(`out = ${r.out}`, `qmin = ${r.q}`, `qmax = ${r.q}`, `r = { ${r.r.join(", ")} }`);
  lines.push(`    [${spell}] = { ${parts.join(", ")} },`);
}
lines.push("  },");
lines.push("}");

fs.mkdirSync(path.dirname(outFile), { recursive: true });
fs.writeFileSync(outFile, lines.join("\n") + "\n");
console.log(`wrote ${path.relative(process.cwd(), outFile)}: ${recipes.size} recipes, ${used.size} professions`);

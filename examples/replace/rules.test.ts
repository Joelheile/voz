import { expect, test } from "bun:test";
import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { apply, compile, describe, RuleStore, type Rule } from "./rules";

const run = (text: string, ...rules: Rule[]) => apply(text, rules.map(compile));

test("replaces whole words and phrases, ignoring case", () => {
  expect(run("I love my air pods.", { from: "air pods", to: "AirPods" })).toBe("I love my AirPods.");
  expect(run("Air  Pods are great", { from: "air pods", to: "AirPods" })).toBe("AirPods are great");
  expect(run("the colour of colourful", { from: "colour", to: "color" })).toBe("the color of colourful");
  expect(run("Ask Eric and Erica", { from: "eric", to: "Erick" })).toBe("Ask Erick and Erica");
});

test("several spellings separated by commas all become the replacement", () => {
  const rule = { from: "raycast, reycast, recast", to: "Raycast" };
  expect(run("Open recast and reycast", rule)).toBe("Open Raycast and Raycast");
});

test("matches words with umlauts and accents as whole words", () => {
  expect(run("Grüße an Müller und Müllers", { from: "müller", to: "Mueller" })).toBe("Grüße an Mueller und Müllers");
});

test("types a $ in the replacement as written", () => {
  expect(run("costs five bucks", { from: "five bucks", to: "$5" })).toBe("costs $5");
});

test("a dictation that is only the shortcut becomes just the snippet", () => {
  const email = { from: "my email", to: "leonard@example.com" };
  expect(run("My email.", email)).toBe("leonard@example.com");
  expect(run("Send it to my email please.", email)).toBe("Send it to leonard@example.com please.");
  const signature = { from: "my signature", to: "Best,\\nLeonard" };
  expect(run("My signature", signature)).toBe("Best,\nLeonard");
});

test("rejects an empty From with a message that says what to do", () => {
  expect(() => compile({ from: " ", to: "x" })).toThrow("From field is empty");
  expect(() => compile({ from: " , ", to: "x" })).toThrow("only commas");
  expect(() => compile({ from: "um", to: " " })).toThrow("With field is empty");
});

test("the store adds, updates, removes and reloads a file edited by hand", () => {
  const path = join(mkdtempSync(join(tmpdir(), "voz-replace-")), "rules.json");
  const store = new RuleStore(path);
  expect(store.apply("air pods")).toBe("air pods");
  expect(store.add({ from: "air pods", to: "AirPods" })).toBe(true);
  expect(store.add({ from: "air pods", to: "AirPods" })).toBe(false);
  expect(store.add({ from: "Air Pods", to: "AirPods Pro" })).toBe(true);
  expect(store.all()).toEqual([{ from: "Air Pods", to: "AirPods Pro" }]);
  expect(store.apply("my air pods")).toBe("my AirPods Pro");
  expect(store.remove("AIR PODS")).toBe(true);
  expect(store.remove("air pods")).toBe(false);
  writeFileSync(path, JSON.stringify([{ from: "voss", to: "Voz" }, { from: "", to: "broken" }, { nope: 1 }]));
  expect(store.apply("I use voss")).toBe("I use Voz");
  expect(() => store.add({ from: "air pods", to: "" })).toThrow();
});

test("describes rules for the list, showing line breaks", () => {
  expect(describe({ from: "sig", to: "Best,\nLeo" })).toBe("sig → Best, ⏎ Leo");
});

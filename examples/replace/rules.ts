import { readFileSync, renameSync, statSync, writeFileSync } from "node:fs";

/**
 * One replacement. `from` is one or more spellings separated by commas.
 * `to` is the text Voz types instead. `\n` in `to` starts a new line.
 */
export type Rule = { from: string; to: string };

type Compiled = { rule: Rule; pattern: RegExp; whole: RegExp; to: string };

const wordChar = "[\\p{L}\\p{N}_]";

/** Writes `\n` and `\t` the way people type them in a one-line field */
function unescape(text: string): string {
  return text.replace(/\\(n|t|\\)/g, (_, c: string) => (c === "n" ? "\n" : c === "t" ? "\t" : "\\"));
}

function variants(from: string): string[] {
  return from
    .split(",")
    .map((variant) => variant.trim())
    .filter(Boolean);
}

function escape(variant: string): string {
  return variant.replace(/[.*+?^${}()|[\]\\]/g, "\\$&").replace(/\s+/g, "\\s+");
}

export function compile(rule: Rule): Compiled {
  const from = rule.from.trim();
  if (!from) throw new Error("Say what to replace: the From field is empty.");
  const to = unescape(rule.to);
  if (!to.trim()) throw new Error("Say what Voz should type: the With field is empty.");
  const spellings = variants(from);
  if (spellings.length === 0) throw new Error("Say what to replace: the From field has only commas.");
  // Longest first, so "air pods pro" wins over "air pods"
  const alternatives = spellings.sort((a, b) => b.length - a.length).map(escape).join("|");
  return {
    rule,
    pattern: new RegExp(`(?<!${wordChar})(?:${alternatives})(?!${wordChar})`, "giu"),
    whole: new RegExp(`^\\s*(?:${alternatives})\\s*[.!?]?\\s*$`, "iu"),
    to,
  };
}

export function apply(text: string, rules: Compiled[]): string {
  // A dictation that is only the shortcut, such as "My email.", becomes just the snippet, without the period
  for (const rule of rules) {
    if (rule.whole.test(text)) return rule.to;
  }
  // A function keeps $ in the replacement literal
  return rules.reduce((result, rule) => result.replace(rule.pattern, () => rule.to), text);
}

/** Keeps the rules in a JSON file, and reads it again only when it changed, so each dictation costs one stat */
export class RuleStore {
  private compiled: Compiled[] = [];
  /** Modification time and size of the file last read, so an edit by hand is noticed */
  private loaded = "";

  constructor(private readonly path: string) {}

  all(): Rule[] {
    this.refresh();
    return this.compiled.map(({ rule }) => rule);
  }

  apply(text: string): string {
    this.refresh();
    return this.compiled.length ? apply(text, this.compiled) : text;
  }

  /** Adds a rule, or changes the replacement of the rule with the same From. Returns false when nothing changed. */
  add(rule: Rule): boolean {
    const added = compile({ from: rule.from.trim(), to: rule.to });
    const rules = this.all();
    const index = rules.findIndex((existing) => same(existing.from, added.rule.from));
    if (index >= 0 && rules[index].to === rule.to && rules[index].from === added.rule.from) return false;
    if (index >= 0) rules[index] = added.rule;
    else rules.push(added.rule);
    this.write(rules);
    return true;
  }

  remove(from: string): boolean {
    const rules = this.all();
    const kept = rules.filter((rule) => !same(rule.from, from));
    if (kept.length === rules.length) return false;
    this.write(kept);
    return true;
  }

  private write(rules: Rule[]) {
    const temporary = `${this.path}.tmp`;
    writeFileSync(temporary, `${JSON.stringify(rules, null, 2)}\n`);
    renameSync(temporary, this.path);
    this.loaded = "";
  }

  private refresh() {
    let version: string;
    try {
      const stats = statSync(this.path);
      version = `${stats.mtimeMs}:${stats.size}`;
    } catch {
      this.compiled = [];
      this.loaded = "";
      return;
    }
    if (version === this.loaded) return;
    const parsed: unknown = JSON.parse(readFileSync(this.path, "utf8"));
    if (!Array.isArray(parsed)) throw new Error(`${this.path} must hold a list of {"from", "to"} rules.`);
    // A broken rule in a hand-edited file is skipped, so the others keep working
    this.compiled = parsed.flatMap((entry) => {
      if (typeof entry?.from !== "string" || typeof entry?.to !== "string") return [];
      try {
        return [compile({ from: entry.from, to: entry.to })];
      } catch (error) {
        console.error((error as Error).message);
        return [];
      }
    });
    this.loaded = version;
  }
}

function same(a: string, b: string): boolean {
  return a.trim().toLowerCase() === b.trim().toLowerCase();
}

/** How a rule reads in a list: `air pods → AirPods`, with line breaks shown as ⏎ */
export function describe(rule: Rule): string {
  return `${rule.from} → ${rule.to.replace(/\n/g, " ⏎ ")}`;
}

import { assert, assertFalse } from "jsr:@std/assert@1";

const text = await Deno.readTextFile(new URL("../Makefile", import.meta.url).pathname);

type Rule = { deps: string[]; recipe: string[] };

/** Targets with their prerequisites and recipe lines (enough Makefile syntax for this project's rules). */
function parse(src: string): Map<string, Rule> {
  const rules = new Map<string, Rule>();
  let current: Rule[] = [];
  for (const line of src.split("\n")) {
    if (line.startsWith("\t")) {
      for (const r of current) r.recipe.push(line.trim());
      continue;
    }
    const m = line.match(/^([A-Za-z0-9_.-]+(?:\s+[A-Za-z0-9_.-]+)*)\s*:(?!=)\s*([^#]*)/);
    if (!m || /^[A-Z_]+\s*[:?+]?=/.test(line)) {
      current = [];
      continue;
    }
    const deps = m[2].trim().split(/\s+/).filter(Boolean);
    current = m[1].split(/\s+/).map((name) => {
      const rule = rules.get(name) ?? { deps: [], recipe: [] };
      rule.deps.push(...deps);
      rules.set(name, rule);
      return rule;
    });
  }
  return rules;
}

/** Every target `test` runs: itself and all its prerequisites, transitively. */
function reachable(rules: Map<string, Rule>, from: string): string[] {
  const seen = new Set<string>();
  const queue = [from];
  while (queue.length) {
    const t = queue.pop()!;
    if (seen.has(t)) continue;
    seen.add(t);
    queue.push(...(rules.get(t)?.deps ?? []));
  }
  return [...seen];
}

const rules = parse(text);

Deno.test("make test never depends on the target that quits the installed app", () => {
  const targets = reachable(rules, "test");
  assert(targets.includes("test-app"), "test should reach test-app");
  assertFalse(targets.includes("stop"));
});

Deno.test("no target reachable from test quits, resets or deletes the real app", () => {
  const destructive = /\b(pkill|killall|tccutil|rm)\b/;
  const realApp = /\$\((APP_NAME|BUNDLE_ID)\)|blue\.luci\.Ding(?!\.dev)|\bDing\b(?!\s*Dev)/;
  for (const target of reachable(rules, "test")) {
    for (const line of rules.get(target)?.recipe ?? []) {
      if (!destructive.test(line)) continue;
      assertFalse(realApp.test(line.replace(/\$\(BUILD_DIR\)[^\s]*/g, "")), `${target} touches the real app: ${line}`);
    }
  }
});

Deno.test("test builds use the dev identity and release builds keep the real one", () => {
  assert(/DEV_BUNDLE_ID\s*:=\s*\$\(BUNDLE_ID\)\.dev\s*$/m.test(text), "the dev id derives from BUNDLE_ID");
  assert(/DEV_APP_NAME\s*:=\s*Ding Dev\s*$/m.test(text));
  assert(/BUNDLE_ID\s*\?=\s*blue\.luci\.Ding\s*$/m.test(text));
  assert(/^test-app:.*\n(?:.*\n)*?.*XCODEBUILD_DEV/m.test(text));
});

async function dryRun(args: string[]): Promise<string> {
  const dir = new URL("..", import.meta.url).pathname;
  const out = await new Deno.Command("make", {
    args: ["-n", "--no-print-directory", "-C", dir, ...args, "RELEASE_KIT=kit", "RELEASE_BUILD=5", "RELEASE_VERSION=1.0.5"],
    stdout: "piped",
    stderr: "null",
  }).output();
  assert(out.success, `make ${args[0]} dry run succeeds`);
  return new TextDecoder().decode(out.stdout);
}

Deno.test("download-macos notarizes, staples and zips to RELEASE_ARTIFACT, and pulls, pushes and publishes nothing", async () => {
  const out = await dryRun(["download-macos", "RELEASE_ARTIFACT=build/out/Ding.zip"]);
  assert(out.includes("notarytool submit"));
  assert(out.includes("stapler staple"));
  assert(/ditto -c -k --keepParent .*build\/out\/Ding\.zip$/m.test(out));
  assertFalse(/git pull|git push|\bgh\b/.test(out));
});

Deno.test("every store-macos action only reaches the store script", async () => {
  const actions = ["show", "version", "whats_new", "listing", "screenshots", "previews", "subscriptions", "settings", "submit", "go_live"];
  for (const action of actions) {
    const out = await dryRun(["store-macos", `STORE_ACTION=${action}`, ...(action === "show" ? ["STORE_DRY=1"] : [])]);
    assert(out.includes("scripts/store_release.ts"), action);
    assertFalse(/archive|export|upload|git pull|git push/i.test(out), action);
  }
});

async function devBundleId(args: string[]): Promise<string> {
  const dir = new URL("..", import.meta.url).pathname;
  const out = await new Deno.Command("make", {
    args: ["-C", dir, "-pn", "--no-print-directory", "-f", "Makefile", ...args, "-q", "nonexistent-target"],
    stdout: "piped",
    stderr: "null",
  }).output();
  const m = new TextDecoder().decode(out.stdout).match(/^DEV_BUNDLE_ID\s*:?=\s*(.*)$/m);
  assert(m, "DEV_BUNDLE_ID is defined");
  return m[1].trim();
}

Deno.test("the dev bundle id is blue.luci.Ding.dev by default and follows a BUNDLE_ID override", async () => {
  assert((await devBundleId([])) === "blue.luci.Ding.dev");
  assert((await devBundleId(["BUNDLE_ID=com.example.MyDing"])) === "com.example.MyDing.dev");
});

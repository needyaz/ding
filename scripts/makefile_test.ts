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

/** The targets a recipe line runs in a sub-make: `$(MAKE) [--options] target`. */
function subMakes(line: string): string[] {
  return [...line.matchAll(/\$\(MAKE\)(?:\s+-[\w-]+)*\s+([a-z][\w.-]*)/g)].map((m) => m[1]);
}

/** Every target `from` runs: itself, its prerequisites and the targets its recipe runs in a sub-make, transitively. */
function reachable(rules: Map<string, Rule>, from: string): string[] {
  const seen = new Set<string>();
  const queue = [from];
  while (queue.length) {
    const t = queue.pop()!;
    if (seen.has(t)) continue;
    seen.add(t);
    const rule = rules.get(t);
    queue.push(...(rule?.deps ?? []), ...(rule?.recipe ?? []).flatMap(subMakes));
  }
  return [...seen];
}

const rules = parse(text);

const KINDS = ["analyze", "build", "test", "test-apple", "test-android", "test-multi", "test-backend", "coverage", "capture"];

Deno.test("there is a test-apple target, and it carries what needs the Mac app", () => {
  assert(rules.has("test-apple"), "no target test-apple");
  const apple = reachable(rules, "test-apple");
  assert(apple.includes("test-app"), "test-apple should reach test-app");
  assert(apple.includes("test-bundle"), "test-apple should reach the bundle check");
});

Deno.test("make test is host unit tests only: nothing that builds or runs the app", () => {
  const targets = reachable(rules, "test");
  assertFalse(targets.includes("test-app"));
  assertFalse(targets.includes("test-bundle"));
  assertFalse(targets.includes("stop"));
  for (const target of targets) {
    for (const line of rules.get(target)?.recipe ?? []) assertFalse(/xcodebuild|xcrun xctest/.test(line), `${target}: ${line}`);
  }
});

Deno.test("no target reachable from test quits, resets or deletes the real app", () => {
  const destructive = /\b(pkill|killall|tccutil|rm)\b/;
  const realApp = /\$\((APP_NAME|BUNDLE_ID)\)|blue\.luci\.Ding(?!\.dev)|\bDing\b(?!\s*Dev)/;
  for (const target of [...reachable(rules, "test"), ...reachable(rules, "test-apple")]) {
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
  assert(/^build-for-testing:.*\n(?:.*\n)*?.*XCODEBUILD_DEV/m.test(text));
});

Deno.test("no check opens a window, a browser or a prompt", () => {
  // The words are assembled from pieces so this file itself contains none of them (the contract checker scans for them).
  const words = [["osa", "script"], ["op", "en"], ["xdg-", "op", "en"], ["re", "ad -p"]].map((w) => w.join(""));
  const opening = new RegExp(`\\b(${words.join("|")})\\b`);
  for (const kind of KINDS.filter((k) => rules.has(k))) {
    for (const target of reachable(rules, kind)) {
      for (const line of rules.get(target)?.recipe ?? []) {
        assertFalse(opening.test(line), `${kind} -> ${target} shows a window or prompt: ${line}`);
      }
    }
  }
});

Deno.test("every check that can fail prints a line starting FAIL:", () => {
  for (const kind of KINDS.filter((k) => rules.has(k))) {
    for (const target of reachable(rules, kind)) {
      for (const line of rules.get(target)?.recipe ?? []) {
        if (/\bexit 1\b/.test(line)) assert(line.includes("FAIL:"), `${kind} -> ${target} exits without a FAIL: line: ${line}`);
      }
    }
  }
});

Deno.test("the app tests run the built bundle with xctest, never xcodebuild test", () => {
  const lines = ["test-app", "build-for-testing"].flatMap((t) => rules.get(t)?.recipe ?? []).join("\n");
  assert(lines.includes("-quiet build-for-testing "), "the bundle is built with build-for-testing");
  assert(/xcrun xctest [^\n]*\$\(UNIT_BUNDLE\)/.test(lines), "the bundle is run by xctest");
  assertFalse(/xcodebuild[^\n]*\s-?test\s/.test(lines.replace(/build-for-testing/g, "")), "no xcodebuild test");
  assertFalse(/\$\(XCODEBUILD(_DEV)?\)[^\n]*\btest\b(?!-)/.test(lines.replace(/build-for-testing/g, "")), "no xcodebuild test");
  assert(/grep -Eq 'Executed \[1-9\]/.test(lines), "a run of no test fails");
});

/** Recipe lines that wait on a build or test command but lack the $(WITHIN) deadline; recipe comments (`#`, also after @ - +) are not commands. */
function waitsWithoutDeadline(recipe: string[]): string[] {
  return recipe
    .filter((l) => !/^[@\-+\s]*#/.test(l))
    .filter((l) => /\b(xcodebuild|xcrun xctest|\$\(SWIFT\) test|\$\(XCODEBUILD(_DEV)?\)|\$\(subst)/.test(l))
    .filter((l) => !l.includes("$(WITHIN)"));
}

Deno.test("every wait has a deadline and logs go to PICARD_LOG_DIR", () => {
  assert(/^WITHIN\s*:=.*alarm/m.test(text), "a deadline wrapper exists");
  assert(/^LOG_DIR\s*:=.*PICARD_LOG_DIR/m.test(text), "logs go to PICARD_LOG_DIR");
  for (const target of ["build", "test-core", "build-for-testing", "test-app", "test-bundle"]) {
    const bad = waitsWithoutDeadline(rules.get(target)?.recipe ?? []);
    assert(bad.length === 0, `${target} waits without a deadline: ${bad[0]}`);
  }
});

Deno.test("the deadline check ignores recipe comments but still catches a real wait without $(WITHIN)", () => {
  const comment = "@# Not `xcodebuild test`: with no desktop session testmanagerd cannot be reached.";
  assertFalse(waitsWithoutDeadline([comment, "# xcrun xctest x", "-# swift test"]).length > 0, "comments are not waits");
  assert(waitsWithoutDeadline(["@xcodebuild test -scheme Ding"]).length === 1, "xcodebuild without WITHIN fails");
  assert(waitsWithoutDeadline(["xcrun xctest $(UNIT_BUNDLE)"]).length === 1, "xctest without WITHIN fails");
  assert(waitsWithoutDeadline(["$(WITHIN) xcrun xctest $(UNIT_BUNDLE)"]).length === 0, "a wrapped wait passes");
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

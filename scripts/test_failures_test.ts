import { assert, assertEquals, assertFalse } from "jsr:@std/assert@1";

const text = await Deno.readTextFile(new URL("../Makefile", import.meta.url).pathname);
const dir = new URL("..", import.meta.url).pathname;

/** The recipe of a target with backslash-joined lines folded into one. */
function recipe(target: string): string {
  const lines = text.split("\n");
  const start = lines.findIndex((l) => l.startsWith(`${target}:`));
  const out: string[] = [];
  for (const line of lines.slice(start + 1)) {
    if (!line.startsWith("\t")) break;
    out.push(line.trim());
  }
  return out.join("\n").replace(/\\\n/g, " ");
}

Deno.test("test-app lists the failing tests from the xctest log", () => {
  const r = recipe("test-app");
  assert(/(echo|printf) .*Failing tests:/.test(r));
  assert(r.includes("grep -E ': error: ' $(LOG_DIR)/xctest.log"));
});

Deno.test("test-app fails when xctest fails and when it runs no test", () => {
  const r = recipe("test-app");
  const run = r.indexOf("xcrun xctest");
  assert(run >= 0);
  assert(r.indexOf("exit 1", run) > run, "a failing xctest exits non-zero");
  assert(r.indexOf("Executed [1-9]", run) > run, "a run of zero tests is a failure");
  assert(r.indexOf("FAIL: xctest ran no test") > run);
});

Deno.test("dry run of make test-apple builds for testing and runs the bundle directly", async () => {
  const { stdout } = await new Deno.Command("make", { args: ["-n", "test-apple"], cwd: dir }).output();
  const out = new TextDecoder().decode(stdout);
  assert(out.includes("build-for-testing -destination 'platform=macOS' -enableCodeCoverage NO"));
  assert(out.includes("xcrun xctest build/Build/Products/Debug/DingTests.xctest"));
  assertFalse(/xcodebuild[^\n]* test -destination/.test(out), "no xcodebuild test");
  for (const flag of ["--filter", "--skip", "-only-testing", "-skip-testing", "--ignore"]) {
    assertFalse(out.includes(flag), flag);
  }
});

Deno.test("dry run of make test leaves no test out and builds no app", async () => {
  const { stdout } = await new Deno.Command("make", { args: ["-n", "test"], cwd: dir }).output();
  const out = new TextDecoder().decode(stdout);
  assert(out.includes("swift test"));
  assert(out.includes("deno test --allow-read --allow-run=make scripts/"));
  assertFalse(out.includes("xcodebuild"));
  assertFalse(out.includes("xctest"));
  for (const flag of ["--filter", "--skip", "-only-testing", "-skip-testing", "--ignore"]) {
    assertFalse(out.includes(flag), flag);
  }
});

Deno.test("the unit-test bundle is not hosted and has its own module name", async () => {
  const yml = await Deno.readTextFile(`${dir}project.yml`);
  const tests = yml.slice(yml.indexOf("\n  DingTests:"), yml.indexOf("\n  ding-mcp:"));
  assertFalse(/^\s*(TEST_HOST|BUNDLE_LOADER):/m.test(tests), "hosted in the app");
  // XcodeGen turns a dependency on an application target into TEST_HOST / BUNDLE_LOADER, which hosts the bundle again.
  assertFalse(/^\s*- target: Ding\s*$/m.test(tests), "depends on the app target, which XcodeGen makes the test host");
  assertEquals(/PRODUCT_MODULE_NAME:\s*(\S+)/.exec(tests)?.[1], "DingTests");
  assert(/- path: Ding\n\s+excludes:/.test(tests), "the bundle compiles the app's sources");
});

Deno.test("no test imports the app's module, which the unit-test bundle compiles itself", async () => {
  const offenders: string[] = [];
  const walk = async (path: string) => {
    for await (const e of Deno.readDir(path)) {
      if (e.isDirectory) await walk(`${path}/${e.name}`);
      else if (e.name.endsWith(".swift") && /^\s*(@testable\s+)?import\s+Ding\s*$/m.test(await Deno.readTextFile(`${path}/${e.name}`))) {
        offenders.push(`${path}/${e.name}`);
      }
    }
  };
  await walk(`${dir}DingTests`);
  assertEquals(offenders, []);
});

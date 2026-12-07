import { assert, assertEquals, assertFalse } from "jsr:@std/assert@1";

const text = await Deno.readTextFile(new URL("../Makefile", import.meta.url).pathname);

/** The test-app recipe with backslash-joined lines folded into one. */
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

Deno.test("test-app reads the result bundle on failure", () => {
  const r = recipe("test-app");
  assert(r.includes("xcrun xcresulttool get test-results tests --path $(BUILD_DIR)/test.xcresult"));
  assert(/(echo|printf) .*Failing tests:/.test(r));
});

Deno.test("test-app exits with the xcodebuild status", () => {
  const r = recipe("test-app");
  const run = r.indexOf("$(XCODEBUILD_DEV)");
  assert(run >= 0);
  const st = r.indexOf("status=$$?");
  assert(st > run);
  assert(r.indexOf("exit $$status") > st);
});

Deno.test("dry run of make test leaves no test out", async () => {
  const { stdout } = await new Deno.Command("make", {
    args: ["-n", "test"],
    cwd: new URL("..", import.meta.url).pathname,
  }).output();
  const out = new TextDecoder().decode(stdout);
  assert(out.includes("swift test"));
  assert(out.includes("-quiet test -destination 'platform=macOS' -enableCodeCoverage NO -resultBundlePath build/test.xcresult"));
  assert(out.includes("deno test --allow-read --allow-run=make scripts/"));
  for (const flag of ["--filter", "--skip", "-only-testing", "-skip-testing", "--ignore"]) {
    assertFalse(out.includes(flag), flag);
  }
  assertEquals(out.includes("status=$?"), true);
});

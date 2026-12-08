import { assertEquals } from "jsr:@std/assert@1";
import { parseLoadCommands, type Program, unresolvedLibraries } from "./bundle_check.ts";

const otoolText = `Load command 11
          cmd LC_LOAD_DYLIB
      cmdsize 56
         name @rpath/libonnxruntime.dylib (offset 24)
Load command 12
          cmd LC_LOAD_WEAK_DYLIB
         name /usr/lib/libweak.dylib (offset 24)
Load command 13
          cmd LC_RPATH
      cmdsize 32
         path @executable_path/../Frameworks (offset 12)
Load command 14
          cmd LC_ID_DYLIB
         name @rpath/ignored.dylib (offset 24)
`;

Deno.test("parseLoadCommands reads libraries and run paths", () => {
  assertEquals(parseLoadCommands(otoolText), {
    libraries: ["@rpath/libonnxruntime.dylib", "/usr/lib/libweak.dylib"],
    rpaths: ["@executable_path/../Frameworks"],
  });
});

const app = "/b/Ding.app";
const present = new Set([`${app}/Contents/Frameworks/libonnxruntime.dylib`]);
const exists = (p: string) => present.has(p);

Deno.test("a library found through the run path resolves", () => {
  const p: Program = {
    path: `${app}/Contents/MacOS/Ding`,
    libraries: ["@rpath/libonnxruntime.dylib", "/usr/lib/libSystem.B.dylib"],
    rpaths: ["@executable_path/../Frameworks"],
  };
  assertEquals(unresolvedLibraries(app, [p], exists), []);
});

Deno.test("a program without the run path is reported, and only its own run paths count", () => {
  const app1: Program = { path: `${app}/Contents/MacOS/Ding`, libraries: [], rpaths: ["@executable_path/../Frameworks"] };
  const helper: Program = {
    path: `${app}/Contents/Helpers/ding-mcp`,
    libraries: ["@rpath/libonnxruntime.dylib"],
    rpaths: ["/usr/lib/swift"],
  };
  assertEquals(unresolvedLibraries(app, [app1, helper], exists), [
    { program: helper.path, library: "@rpath/libonnxruntime.dylib" },
  ]);
});

Deno.test("a run path that leaves the bundle does not resolve", () => {
  const p: Program = {
    path: `${app}/Contents/Helpers/ding-mcp`,
    libraries: ["@rpath/libonnxruntime.dylib"],
    rpaths: ["@loader_path/../../.."],
  };
  assertEquals(unresolvedLibraries(app, [p], () => true).length, 1);
});

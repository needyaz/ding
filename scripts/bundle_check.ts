// Checks that every @rpath library loaded by a program inside a .app resolves, through that program's own run paths,
// to a file inside the bundle. Usage: deno run --allow-read --allow-run=otool scripts/bundle_check.ts <path to .app>

export interface Program {
  path: string;
  libraries: string[];
  rpaths: string[];
}

/** The install names a program loads and its run paths, from the text of `otool -l`. */
export function parseLoadCommands(otoolOutput: string): { libraries: string[]; rpaths: string[] } {
  const libraries: string[] = [];
  const rpaths: string[] = [];
  let cmd = "";
  for (const line of otoolOutput.split("\n")) {
    const c = line.match(/^\s*cmd (\S+)/);
    if (c) {
      cmd = c[1];
      continue;
    }
    const m = line.match(/^\s*(name|path) (.+?) \(offset \d+\)\s*$/);
    if (!m) continue;
    if (m[1] === "name" && ["LC_LOAD_DYLIB", "LC_LOAD_WEAK_DYLIB", "LC_REEXPORT_DYLIB"].includes(cmd)) {
      libraries.push(m[2]);
    } else if (m[1] === "path" && cmd === "LC_RPATH") {
      rpaths.push(m[2]);
    }
  }
  return { libraries, rpaths };
}

function normalize(path: string): string {
  const out: string[] = [];
  for (const part of path.split("/")) {
    if (part === "" || part === ".") continue;
    if (part === "..") out.pop();
    else out.push(part);
  }
  return "/" + out.join("/");
}

/** The @rpath libraries that none of their program's own run paths resolves to an existing file inside the app. */
export function unresolvedLibraries(
  appPath: string,
  programs: Program[],
  fileExists: (path: string) => boolean,
): { program: string; library: string }[] {
  const inside = normalize(appPath) + "/";
  const result: { program: string; library: string }[] = [];
  for (const program of programs) {
    const dir = program.path.replace(/\/[^/]*$/, "");
    for (const library of program.libraries) {
      if (!library.startsWith("@rpath/")) continue;
      const rest = library.slice("@rpath/".length);
      const found = program.rpaths.some((rpath) => {
        const base = rpath.replace(/^@(executable_path|loader_path)(?=\/|$)/, dir);
        const candidate = normalize(`${base}/${rest}`);
        return candidate.startsWith(inside) && fileExists(candidate);
      });
      if (!found) result.push({ program: program.path, library });
    }
  }
  return result;
}

async function otool(path: string): Promise<string | null> {
  const out = await new Deno.Command("otool", { args: ["-l", path], stdout: "piped", stderr: "null" }).output();
  return out.success ? new TextDecoder().decode(out.stdout) : null;
}

async function programsIn(appPath: string): Promise<Program[]> {
  const programs: Program[] = [];
  for (const sub of ["Contents/MacOS", "Contents/Helpers"]) {
    try {
      for await (const entry of Deno.readDir(`${appPath}/${sub}`)) {
        if (!entry.isFile) continue;
        const path = `${appPath}/${sub}/${entry.name}`;
        const text = await otool(path); // fails for anything that is not a Mach-O file
        if (text !== null) programs.push({ path, ...parseLoadCommands(text) });
      }
    } catch (e) {
      if (!(e instanceof Deno.errors.NotFound)) throw e;
    }
  }
  return programs;
}

function exists(path: string): boolean {
  try {
    return Deno.statSync(path).isFile;
  } catch {
    return false;
  }
}

if (import.meta.main) {
  const arg = Deno.args.length === 1 ? Deno.args[0] : "";
  if (!arg) {
    console.error("usage: bundle_check.ts <path to .app>");
    Deno.exit(2);
  }
  const appPath = normalize(arg.startsWith("/") ? arg : `${Deno.cwd()}/${arg}`);
  if (!exists(`${appPath}/Contents/Info.plist`)) {
    console.error(`✗ no app at ${appPath}`);
    Deno.exit(1);
  }
  const programs = await programsIn(appPath);
  if (programs.length === 0) {
    console.error(`✗ no program found in ${appPath}`);
    Deno.exit(1);
  }
  const bad = unresolvedLibraries(appPath, programs, exists);
  for (const b of bad) console.error(`✗ ${b.program} loads ${b.library}, which its run paths do not find inside the bundle`);
  if (bad.length > 0) Deno.exit(1);
  console.log(`✓ ${programs.length} programs: every @rpath library resolves inside the bundle`);
}

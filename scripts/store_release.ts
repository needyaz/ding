/**
 * One App Store step per run, for the factory: `make store-macos STORE_ACTION=<action>`. It never builds or sends a binary.
 * Every action converges on its goal, so running it again is safe, and the exit code is 0 only when it did what was asked.
 *
 *   show, version, whats_new, listing, screenshots, previews, subscriptions, settings, submit, go_live
 *
 * `runStoreAction` holds the logic and reaches the store only through `Store`; the real store (App Store Connect, through
 * the same scripts the `make` targets run) is built under `import.meta.main`, so importing this file needs no credentials.
 */

import { asc, ascJwt, type AscVersion, createVersion, EDITABLE_STATES, findApp, type Json, macVersions } from "./lib/asc.ts";

export type StorePart = "listing" | "screenshots" | "settings";

export interface Store {
  differs(part: StorePart, version: string): Promise<boolean>;
  locales(): Promise<string[]>;
  versions(): Promise<AscVersion[]>;
  setVersion(version: string): Promise<void>;
  setWhatsNew(version: string, text: string): Promise<void>;
  apply(part: StorePart, version: string): Promise<void>;
  submit(version: string): Promise<void>;
  release(versionId: string): Promise<void>;
}

const PARTS: StorePart[] = ["listing", "screenshots", "settings"];
export const ACTIONS = ["show", "version", "whats_new", "listing", "screenshots", "previews", "subscriptions", "settings", "submit", "go_live"];

/** Runs one action and returns the exit code. Never exits the process and never rejects. */
export async function runStoreAction(
  env: Record<string, string>,
  store: Store,
  print: (line: string) => void = console.log,
): Promise<number> {
  const action = env.STORE_ACTION ?? "";
  const version = env.RELEASE_VERSION ?? "";
  const dry = env.STORE_DRY === "1";
  if (!ACTIONS.includes(action)) {
    print(`✗ unknown STORE_ACTION "${action}": nothing was changed`);
    return 1;
  }
  try {
    if (action === "show") {
      const differs = {} as Record<StorePart, boolean>;
      for (const part of PARTS) differs[part] = await store.differs(part, version);
      const locales = await store.locales();
      const parts = {
        listing: { differs: differs.listing },
        screenshots: { differs: differs.screenshots },
        previews: { differs: false },
        subscriptions: { differs: false },
        settings: { differs: differs.settings },
      };
      print(`STORE_RESULT ${JSON.stringify({ parts, locales })}`);
      return 0;
    }
    if (action === "previews" || action === "subscriptions") {
      print(`✓ Ding has no ${action}: nothing to do`);
      return 0;
    }
    if (!version) {
      print("✗ RELEASE_VERSION is required: nothing was changed");
      return 1;
    }
    if (dry) {
      print(`dry run: would run ${action} for ${version}`);
      return 0;
    }
    switch (action) {
      case "version":
        await store.setVersion(version);
        break;
      case "whats_new": {
        const text = env.RELEASE_WHATS_NEW ?? "";
        if (text.trim() === "") {
          print("✗ RELEASE_WHATS_NEW is empty: nothing was changed");
          return 1;
        }
        await store.setWhatsNew(version, text);
        break;
      }
      case "listing":
      case "screenshots":
      case "settings":
        await store.apply(action, version);
        break;
      case "submit":
        await store.submit(version);
        break;
      case "go_live": {
        const found = (await store.versions()).find((v) => v.versionString === version);
        if (!found) {
          print(`✗ no macOS version named ${version} on the store`);
          return 1;
        }
        if (found.state === "READY_FOR_SALE") {
          print(`✓ ${version} is already released`);
          return 0;
        }
        if (found.state !== "PENDING_DEVELOPER_RELEASE") {
          print(`✗ ${version} is ${found.state}: Apple has not approved it for release yet`);
          return 1;
        }
        await store.release(found.id);
        break;
      }
    }
    print(`✓ ${action} ${version} done`);
    return 0;
  } catch (e) {
    print(`✗ ${action} failed: ${e instanceof Error ? e.message : String(e)}`);
    return 1;
  }
}

// ---------------------------------------------------------------------------
// The real store
// ---------------------------------------------------------------------------

const DENO = ["run", "--allow-net", "--allow-env", "--allow-read"];

/** Runs one of the listing scripts. Its exit code and whether it printed to stderr tell a difference from a failed read. */
async function script(file: string, args: string[], env: Record<string, string> = {}, quiet = false) {
  const out = await new Deno.Command("deno", { args: [...DENO, `scripts/${file}`, ...args], env, stdout: quiet ? "piped" : "inherit", stderr: quiet ? "piped" : "inherit" }).output();
  return { code: out.code, stderr: quiet ? new TextDecoder().decode(out.stderr) : "" };
}

export function realStore(): Store {
  let session: Promise<{ jwt: string; appId: string }> | undefined;
  const connect = () => session ??= ascJwt().then(async (jwt) => ({ jwt, appId: await findApp(jwt) }));
  const versions = async () => {
    const { jwt, appId } = await connect();
    return macVersions(jwt, appId);
  };
  const named = async (version: string) => {
    const found = (await versions()).find((v) => v.versionString === version);
    if (!found) throw new Error(`no macOS version named ${version} on the store`);
    return found;
  };
  const files: Record<StorePart, { file: string; read: string[]; write: string[] }> = {
    listing: { file: "listing_metadata.ts", read: ["diff"], write: ["apply"] },
    screenshots: { file: "listing_screenshots.ts", read: ["diff"], write: ["apply"] },
    settings: { file: "store_setup.ts", read: ["diff"], write: ["apply"] },
  };
  return {
    async differs(part) {
      // The diff scripts exit 1 for a difference (printed to stdout) and for a failed read (printed to stderr).
      // RELEASE_WHATS_NEW is left out so the What's new text is not counted.
      const { file, read } = files[part];
      const { code, stderr } = await script(file, read, { RELEASE_WHATS_NEW: "" }, true);
      if (code === 0) return false;
      if (code === 1 && stderr.trim() === "") return true;
      throw new Error(`could not read the ${part}: ${stderr.trim().split("\n").pop() ?? `exit ${code}`}`);
    },
    async locales() {
      const { jwt } = await connect();
      const picked = (await versions()).find((v) => EDITABLE_STATES.has(v.state)) ?? (await versions())[0];
      if (!picked) return [];
      const locs = await asc(jwt, `/appStoreVersions/${picked.id}/appStoreVersionLocalizations`);
      return locs.data.map((l: Json) => l.attributes.locale as string);
    },
    versions,
    async setVersion(version) {
      const { jwt, appId } = await connect();
      const all = await versions();
      if (all.some((v) => v.versionString === version)) return;
      const editable = all.find((v) => EDITABLE_STATES.has(v.state));
      if (editable) {
        await asc(jwt, `/appStoreVersions/${editable.id}`, {
          method: "PATCH",
          body: JSON.stringify({ data: { type: "appStoreVersions", id: editable.id, attributes: { versionString: version } } }),
        });
      } else {
        await createVersion(jwt, appId, version);
      }
      if (!(await versions()).some((v) => v.versionString === version && EDITABLE_STATES.has(v.state))) {
        throw new Error(`the store did not keep version ${version}`);
      }
    },
    async setWhatsNew(version, text) {
      const { jwt } = await connect();
      const target = await named(version);
      const locs = await asc(jwt, `/appStoreVersions/${target.id}/appStoreVersionLocalizations`);
      const en = locs.data.find((l: Json) => l.attributes.locale === "en-US");
      if (!en) throw new Error("the version has no en-US localization yet: apply the listing first");
      await asc(jwt, `/appStoreVersionLocalizations/${en.id}`, {
        method: "PATCH",
        body: JSON.stringify({ data: { type: "appStoreVersionLocalizations", id: en.id, attributes: { whatsNew: text } } }),
      });
      const back = await asc(jwt, `/appStoreVersionLocalizations/${en.id}`);
      if (back.data.attributes.whatsNew !== text) throw new Error("What's new did not stick");
    },
    async apply(part, version) {
      const { file, write } = files[part];
      const args = part === "listing" ? [...write, "--create-version", version] : write;
      const { code } = await script(file, args);
      if (code !== 0) throw new Error(`${part} was not applied (exit ${code})`);
    },
    async submit(version) {
      const { code } = await script("submit.ts", ["--version", version]);
      if (code !== 0) throw new Error(`submit failed (exit ${code})`);
    },
    async release(versionId) {
      const { jwt } = await connect();
      await asc(jwt, `/appStoreVersionReleaseRequests`, {
        method: "POST",
        body: JSON.stringify({ data: { type: "appStoreVersionReleaseRequests", relationships: { appStoreVersion: { data: { type: "appStoreVersions", id: versionId } } } } }),
      });
    },
  };
}

if (import.meta.main) {
  const names = ["STORE_ACTION", "STORE_DRY", "RELEASE_VERSION", "RELEASE_BUILD", "RELEASE_WHATS_NEW"];
  const env: Record<string, string> = {};
  for (const name of names) env[name] = Deno.env.get(name) ?? "";
  Deno.exit(await runStoreAction(env, realStore()));
}

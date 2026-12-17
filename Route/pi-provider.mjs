import { mkdirSync, renameSync, unlinkSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

// Provider registrations are process-local. Never rewrite Pi's saved catalogs.
export default function (pi) {
  if (process.stdout.isTTY) {
    const directory = join(homedir(), "Library/Application Support/Rex Projects/Pi/sessions");
    const registration = join(directory, process.pid + ".json");
    // Pi can change sessions without changing its PID. Keep this separate
    // from OSC status and titles, both of which Pi may overwrite.
    function registerSession(ctx) {
      const temp = registration + ".tmp";
      try {
        const sessionId = ctx.sessionManager.getSessionId();
        mkdirSync(directory, { recursive: true, mode: 0o700 });
        writeFileSync(temp, JSON.stringify({ pid: process.pid, sessionId }), { flag: "wx", mode: 0o600 });
        renameSync(temp, registration);
      } catch {
        // A read-only home must not prevent the terminal from starting.
        try { unlinkSync(temp); } catch {}
      }
    }
    pi.on("session_shutdown", () => {
      try { unlinkSync(registration); } catch {}
    });
    let firstPrompt;
    function title(ctx) {
      const value = ctx.sessionManager.getSessionName()?.trim() || firstPrompt || "";
      const line = value.trim().split(/\r?\n/)[0].replace(/[\x00-\x1f\x7f-\x9f]/g, " ");
      return Array.from(line).slice(0, 120).join("");
    }
    function updateTitle(ctx) {
      const text = title(ctx);
      // Pi also publishes native status records, sometimes with no message
      // or with an error instead of a name. Keep the title independent.
      if (ctx.hasUI && text) ctx.ui.setTitle("π · " + text);
    }
    function report(state, ctx) {
      const encoded = Buffer.from(title(ctx)).toString("base64");
      process.stdout.write(`\x1b]7501;state=${state}:app=pi${encoded ? ":msg=" + encoded : ""}\x07`);
    }
    pi.on("session_start", (_event, ctx) => {
      registerSession(ctx);
      const message = ctx.sessionManager.getBranch().find(e => e.type === "message" && e.message.role === "user")?.message;
      const content = message?.content;
      firstPrompt = typeof content === "string" ? content : content?.find(c => c.type === "text")?.text;
      report("idle", ctx);
      // Pi sets its default directory title during startup and session switches.
      setImmediate(() => updateTitle(ctx));
    });
    pi.on("before_agent_start", (event, ctx) => {
      firstPrompt ||= event.prompt;
      updateTitle(ctx);
    });
    pi.on("session_info_changed", (_event, ctx) => setImmediate(() => updateTitle(ctx)));
    pi.on("agent_start", (_event, ctx) => report("working", ctx));
    pi.on("agent_end", (_event, ctx) => report("done", ctx));
  }
  if (!process.env.REX_PI_PROVIDER) return;
  const sources = JSON.parse(process.env.REX_PI_PROVIDER);
  const selected = new Set(sources.map(source => source.id));
  for (const source of sources) register(pi, source);
  // --models controls cycling and the scoped picker. Tab and RPC also use
  // the full registry, including providers added by other extensions.
  pi.on("session_start", (_event, ctx) => {
    const available = new Set(ctx.modelRegistry.getAvailable().map(model => model.provider));
    for (const id of available) {
      if (!selected.has(id)) pi.registerProvider(id, { models: [] });
    }
  });
}

function register(pi, source) {
  const anthropic = source.source === "claude";
  const api = anthropic ? "anthropic-messages" : "openai-responses";
  const baseUrl = anthropic ? source.url.replace(/\/v1\/?$/, "") : source.url;
  const models = source.models.map(id => {
    const known = pi.modelRegistry?.find(anthropic ? "anthropic" : "openai", id);
    return {
      id, name: id, reasoning: known?.reasoning ?? false,
      input: known?.input ?? ["text"],
      contextWindow: known?.contextWindow ?? 128000,
      maxTokens: known?.maxTokens ?? 8192,
      cost: known?.cost ?? { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 }
    };
  });
  pi.registerProvider(source.id, {
    name: source.name + (anthropic ? " · Claude" : " · Codex"), baseUrl, api, models,
    apiKey: "$REX_PI_KEY",
    ...(anthropic && source.bearer ? {authHeader: true} : {})
  });
}

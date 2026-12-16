// Provider registrations are process-local. Never rewrite Pi's saved catalogs.
export default function (pi) {
  if (process.stdout.isTTY) {
    let firstPrompt;
    const report = (state, ctx) => {
      const title = (ctx.sessionManager.getSessionName() || firstPrompt || "").trim().split(/\r?\n/)[0];
      const encoded = Buffer.from(Array.from(title).slice(0, 80).join("")).toString("base64");
      process.stdout.write(`\x1b]7501;state=${state}:app=pi${encoded ? ":title=" + encoded : ""}\x07`);
    };
    pi.on("session_start", (_event, ctx) => {
      const message = ctx.sessionManager.getBranch().find(e => e.type === "message" && e.message.role === "user")?.message;
      firstPrompt = typeof message?.content === "string" ? message.content : message?.content.find(c => c.type === "text")?.text;
      report("idle", ctx);
    });
    pi.on("before_agent_start", event => { firstPrompt ||= event.prompt; });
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

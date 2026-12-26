// Non-blocking Web Worker loading the Wasm-GC engine (with automatic ESM JS fallback).
let api = null;
let runtimeMode = "uninitialized";

async function initEngine() {
  if (api) return;
  try {
    const resp = await fetch("./dist/liweneval.wasm");
    if (resp.ok && typeof WebAssembly.instantiateStreaming === "function") {
      const { instance } = await WebAssembly.instantiateStreaming(
        resp,
        {},
        { builtins: ["js-string"], importedStringConstants: "_" },
      );
      api = instance.exports;
      runtimeMode = "wasm-gc";
      return;
    }
  } catch (_) {
    // Fall back transparently to the identical MoonBit-compiled ESM JS module.
  }
  api = await import("./dist/liweneval.js");
  runtimeMode = "js-fallback";
}

self.onmessage = async (ev) => {
  const { id, op, payload } = ev.data;
  try {
    await initEngine();
    const t0 = performance.now();
    let raw;
    switch (op) {
      case "version":
        raw = api.liweneval_version();
        break;
      case "check_spec":
        raw = api.liweneval_check_spec(payload);
        break;
      case "verify":
        raw = api.liweneval_verify(JSON.stringify(payload));
        break;
      case "diff":
        raw = api.liweneval_diff(JSON.stringify(payload));
        break;
      case "compare_stats":
        raw = api.liweneval_compare_stats(JSON.stringify(payload));
        break;
      case "chaos_simulate":
        raw = api.liweneval_chaos_simulate(JSON.stringify(payload));
        break;
      default:
        throw new Error(`Unknown op: ${op}`);
    }
    const elapsedMs = +(performance.now() - t0).toFixed(2);
    self.postMessage({ id, ok: true, mode: runtimeMode, elapsedMs, result: JSON.parse(raw) });
  } catch (err) {
    self.postMessage({ id, ok: false, error: String(err) });
  }
};

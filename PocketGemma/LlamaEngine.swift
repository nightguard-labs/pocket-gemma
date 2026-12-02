import Foundation
import llama

/// Runs a GGUF model fully on the phone via llama.cpp (Metal).
/// Not thread-safe: call everything from one serial queue (ChatModel does).
final class LlamaEngine {
    private var model: OpaquePointer?
    private var ctx: OpaquePointer?
    private var vocab: OpaquePointer?
    private var sampler: UnsafeMutablePointer<llama_sampler>?
    /// Tokens currently in the KV cache (lets us reuse the shared prompt prefix each turn).
    private var cached: [llama_token] = []
    private(set) var nCtx: Int = 0
    var stopFlag = false

    enum EngineError: Error, LocalizedError {
        case load(String)
        var errorDescription: String? { if case .load(let s) = self { return s }; return nil }
    }

    init(path: String, contextSize: UInt32 = 4096) throws {
        llama_backend_init()
        var mp = llama_model_default_params()
        mp.n_gpu_layers = 99
        mp.load_mode = LLAMA_LOAD_MODE_MMAP
        // Gemma's per-layer embeddings are huge; read their rows on demand so they
        // stay in the (evictable) memory-mapped file instead of RAM.
        mp.lazy_mode = LLAMA_LAZY_MODE_ON
        guard let m = llama_model_load_from_file(path, mp) else {
            throw EngineError.load("Could not load the model file (out of memory, or not a GGUF).")
        }
        model = m
        var cp = llama_context_default_params()
        cp.n_ctx = contextSize
        cp.n_batch = 512
        cp.n_ubatch = 512
        cp.n_threads = 4
        cp.n_threads_batch = 4
        guard let c = llama_init_from_model(m, cp) else {
            llama_model_free(m); model = nil
            throw EngineError.load("Model loaded but the context could not be created (memory).")
        }
        ctx = c
        nCtx = Int(llama_n_ctx(c))
        vocab = llama_model_get_vocab(m)
        let chain = llama_sampler_chain_init(llama_sampler_chain_default_params())
        llama_sampler_chain_add(chain, llama_sampler_init_top_k(64))
        llama_sampler_chain_add(chain, llama_sampler_init_top_p(0.95, 1))
        llama_sampler_chain_add(chain, llama_sampler_init_temp(0.8))
        llama_sampler_chain_add(chain, llama_sampler_init_dist(UInt32.random(in: 1...UInt32.max)))
        sampler = chain
    }

    deinit {
        if let s = sampler { llama_sampler_free(s) }
        if let c = ctx { llama_free(c) }
        if let m = model { llama_model_free(m) }
    }

    func tokenize(_ text: String) -> [llama_token] {
        let utf8 = Array(text.utf8CString.dropLast()).map { $0 }
        let cap = utf8.count + 16
        var toks = [llama_token](repeating: 0, count: cap)
        let n = utf8.withUnsafeBufferPointer { b in
            llama_tokenize(vocab, b.baseAddress, Int32(b.count), &toks, Int32(cap), false, true)
        }
        return n > 0 ? Array(toks[0..<Int(n)]) : []
    }

    private func piece(_ t: llama_token) -> [UInt8] {
        var buf = [CChar](repeating: 0, count: 64)
        var n = llama_token_to_piece(vocab, t, &buf, 64, 0, false)
        if n < 0 {
            buf = [CChar](repeating: 0, count: Int(-n))
            n = llama_token_to_piece(vocab, t, &buf, -n, 0, false)
        }
        return buf.prefix(Int(max(n, 0))).map { UInt8(bitPattern: $0) }
    }

    /// Feed `prompt` (the whole conversation, already formatted) and stream the reply.
    /// Stops at end-of-turn, at any `stops` string, or at maxTokens.
    func generate(prompt: String, stops: [String], maxTokens: Int = 768,
                  onText: (String) -> Void) throws -> String {
        guard let ctx = ctx, let sampler = sampler else { return "" }
        stopFlag = false
        let toks = tokenize(prompt)
        guard toks.count < nCtx - 64 else { throw EngineError.load("Conversation too long — tap New Chat.") }

        // Reuse the KV cache for the part of the prompt we already processed.
        var common = 0
        while common < min(cached.count, toks.count) && cached[common] == toks[common] { common += 1 }
        if common == toks.count { common -= 1 }   // always decode at least one token to get logits
        let mem = llama_get_memory(ctx)
        _ = llama_memory_seq_rm(mem, 0, llama_pos(common), -1)
        cached = Array(cached.prefix(common))

        var i = common
        while i < toks.count {
            let n = min(512, toks.count - i)
            var chunk = Array(toks[i..<(i + n)])
            let rc = chunk.withUnsafeMutableBufferPointer { b in
                llama_decode(ctx, llama_batch_get_one(b.baseAddress, Int32(n)))
            }
            if rc != 0 { cached = []; llama_memory_clear(mem, true); throw EngineError.load("Decode failed (\(rc)).") }
            cached.append(contentsOf: chunk)
            i += n
        }

        var bytes: [UInt8] = []
        var out = ""
        let budget = min(maxTokens, nCtx - cached.count - 8)
        for _ in 0..<max(budget, 0) {
            if stopFlag { break }
            var t = llama_sampler_sample(sampler, ctx, -1)
            if llama_vocab_is_eog(vocab, t) { break }
            bytes += piece(t)
            if let s = String(bytes: bytes, encoding: .utf8) {
                bytes = []
                out += s
                if let hit = stops.compactMap({ out.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }) {
                    out = String(out[..<hit.lowerBound])
                    // Token still gets cached so the next prompt prefix lines up as well as possible.
                    _ = withUnsafeMutablePointer(to: &t) { llama_decode(ctx, llama_batch_get_one($0, 1)) }
                    cached.append(t)
                    onText(out)
                    return out
                }
                onText(out)
            }
            let rc = withUnsafeMutablePointer(to: &t) { llama_decode(ctx, llama_batch_get_one($0, 1)) }
            if rc != 0 { break }
            cached.append(t)
        }
        return out
    }

    func reset() {
        if let ctx = ctx { llama_memory_clear(llama_get_memory(ctx), true) }
        cached = []
    }
}

import Foundation
import CryptoKit
#if canImport(llama)
import llama
#endif

enum QwenFile: String, Sendable {
    case vl, q35
    var title:String { self == .vl ? "Qwen3-VL 4B" : "Qwen3.5 4B" }
    var size:Int { self == .vl ? 2_497_888_288 : 2_648_593_216 }
    var digest:String {
        switch self {
        case .vl: "3a859c4dca6883593e389a08987f04762f2a374d475cabc1538360473a72b1da"
        case .q35: "a9d0a3e1d8c91732a3812becd31f8d4a8ff57414903f226306069f0437e2ac50"
        }
    }
    var staged:URL { URL.cachesDirectory.appending(path:self == .vl ? "qwen3vl-4b.pending" : "qwen35-4b.pending") }
    var target:URL { URL.applicationSupportDirectory.appending(path:self == .vl ? "Qwen3VL-4B-Instruct-Q4_K_M.gguf" : "Qwen35-4B-Q4_K_M.gguf") }
    // The non-thinking generation prefix specified by the GGUF chat template.
    var prefix:String { self == .vl ? "" : "<think>\n\n</think>\n\n" }
    func complete(_ url:URL) -> Bool {
        ModelTransfer.length(url) == size
    }
    private var remainder:URL { staged.appendingPathExtension("tail") }
    var stagedReady:Bool {
        complete(staged) || ModelTransfer.canResume(staged,remainder,size:size)
    }
    var present:Bool { complete(target) || stagedReady }
    func installStaged() throws {
        do {
            if complete(staged) {
                try install(staged)
                try? FileManager.default.removeItem(at:remainder)
            } else {
                // A terminated install can leave a complete scratch file. Only
                // promote a regular file after the normal full digest check.
                let fm = FileManager.default
                let entries = try fm.contentsOfDirectory(at:URL.cachesDirectory,includingPropertiesForKeys:nil)
                if let candidate = entries.first(where:{ UUID(uuidString:$0.lastPathComponent) != nil && complete($0) }),
                   (try? install(candidate)) != nil {
                    try? fm.removeItem(at:staged)
                    try? fm.removeItem(at:remainder)
                    return
                }
                try Task.checkCancellation()
                try ModelTransfer.join(staged,remainder,size:size,install:install)
            }
        } catch let issue as LiveIssue {
            throw issue
        } catch {
            try Task.checkCancellation()
            throw LiveIssue("Could not prepare the local model. Check free storage and the staged files (error \((error as NSError).code)).")
        }
    }
    func verify(_ url:URL) throws {
        guard complete(url) else { throw LiveIssue("Choose the verified \(title) Q4_K_M file.") }
        var hash = SHA256()
        try ModelTransfer.read(url) { hash.update(data:$0) }
        guard hash.finalize().map({String(format:"%02x",$0)}).joined()==digest else {
            throw LiveIssue("The Qwen file didn’t match the verified model. Import the original weights.")
        }
    }
    func install(_ url:URL) throws {
        try verify(url)
        let fm = FileManager.default
        try fm.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true)
        var file = url
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try file.setResourceValues(attributes)
        if fm.fileExists(atPath:target.path) {
            _ = try fm.replaceItemAt(target,withItemAt:file,options:.usingNewMetadataOnly)
        } else { try fm.moveItem(at:file,to:target) }
    }
}

// The Qwen3.5 image encoder is a separate, optional GGUF. Plain-text
// requests never load its weights or initialize a vision context.
private enum QwenVision {
    static let size = 675_569_120
    static let digest = "e56a899b1540860385465756dd308c84417410b94dbc1c380adffd20a921ca60"
    static var staged:URL { URL.cachesDirectory.appending(path:"qwen35-vision.pending") }
    static var target:URL { URL.applicationSupportDirectory.appending(path:"Qwen35-4B-mmproj.gguf") }
    static var remainder:URL { staged.appendingPathExtension("tail") }
    static var stagedReady:Bool {
        ModelTransfer.length(staged) == size || ModelTransfer.canResume(staged,remainder,size:size)
    }
    static func verifiedFile(_ override:URL?) throws -> URL {
        let promote = override == nil && stagedReady
        func verify(_ file:URL) throws {
            guard ModelTransfer.length(file) == size else { throw LiveIssue("Install the Qwen3.5 image projector first.") }
            var hash = SHA256()
            try ModelTransfer.read(file) { hash.update(data:$0) }
            guard hash.finalize().map({ String(format:"%02x",$0) }).joined() == digest else {
                throw LiveIssue("The image projector did not match Qwen3.5. Install the original projector.")
            }
        }
        guard promote else {
            let file = override ?? target
            try verify(file)
            return file
        }
        func install(_ source:URL) throws {
            try verify(source)
            let fm = FileManager.default
            try fm.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true)
            var file = source
            var attrs = URLResourceValues()
            attrs.isExcludedFromBackup = true
            try file.setResourceValues(attrs)
            if fm.fileExists(atPath:target.path) {
                _ = try fm.replaceItemAt(target,withItemAt:file,options:.usingNewMetadataOnly)
            } else { try fm.moveItem(at:file,to:target) }
        }
        if ModelTransfer.length(staged) == size {
            try install(staged)
            try? FileManager.default.removeItem(at:remainder)
        } else {
            try ModelTransfer.join(staged,remainder,size:size,install:install)
        }
        return target
    }
}

extension ChatEngine {
    var runner:QwenRunner? {
        switch self {
        case .apple, .sol: nil
        case .qwen: QwenRunner.shared
        case .qwen35: QwenRunner.q35
        }
    }
}

actor QwenRunner: ChatInference {
    static let q35 = QwenRunner(weights:.q35)
    static let shared = QwenRunner()
    private var model:OpaquePointer?
    private var projector:OpaquePointer?
    private let projectorPath:URL?
    private let path:URL?
    let weights:QwenFile
    init(file:URL? = nil, weights:QwenFile = .vl, projectorFile:URL? = nil) {
        projectorPath = projectorFile?.resolvingSymlinksInPath()
        path = file?.resolvingSymlinksInPath()
        self.weights = weights
    }

    func importFile(_ url:URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard weights.complete(url) else { throw LiveIssue("Select the verified \(weights.title) GGUF file.") }
        let temp = URL.cachesDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:temp) }
        try FileManager.default.copyItem(at:url,to:temp)
        try weights.install(temp)
        unload()
    }

    func unload() {
        #if canImport(llama)
        if let projector { mtmd_free(projector) }
        projector = nil
        if let model { llama_model_free(model) }
        #endif
        model = nil
    }

    func prepare() throws {
        #if canImport(llama)
        if model != nil { return }
        let file = path ?? weights.target
        if path == nil && !weights.complete(file) && weights.stagedReady {
            try weights.installStaged()
        } else { try weights.verify(file) }
        try Task.checkCancellation()
        #if DEBUG && os(iOS)
        if CommandLine.arguments.contains("--bench-" + weights.rawValue) {
            let path = URL.documentsDirectory.appending(path:"live-check.txt")
            try? ("bench " + weights.rawValue + " verified").write(to:path,atomically:true,encoding:.utf8)
        }
        #endif
        _ = Self.backend
        var params = llama_model_default_params()
        // The app can be in the background for a read-only menu choice.
        // Keep inference on CPU so it never submits Metal work then.
        #if os(macOS) && MAC_BENCH_METAL
        params.n_gpu_layers = 99
        #else
        params.n_gpu_layers = 0
        #endif
        params.load_mode = LLAMA_LOAD_MODE_MMAP
        guard let loaded = llama_model_load_from_file(file.path,params) else {
            throw LiveIssue("Qwen could not load. Check available memory or switch models.")
        }
        model = loaded
        #else
        throw LiveIssue("Qwen needs a physical iPhone. Choose Apple Intelligence in the simulator.")
        #endif
    }

    // A cheap presence check. The first use verifies both complete digests.
    func visionAvailable() -> Bool {
        #if canImport(llama)
        guard weights == .q35, model != nil || (path.map(weights.complete) ?? weights.present) else { return false }
        return projector != nil || ModelTransfer.length(projectorPath ?? QwenVision.target) == QwenVision.size ||
            (projectorPath == nil && QwenVision.stagedReady)
        #else
        return false
        #endif
    }

    func reply(_ form:OutputForm,instructions:String,input:String) async throws -> Data {
        try generate(form,instructions:instructions,input:input,image:nil)
    }

    func reply(_ form:OutputForm,instructions:String,input:String,image:Data) async throws -> Data {
        guard visionAvailable() else { throw LiveIssue("Qwen3.5 vision is unavailable. Check both model files.") }
        return try generate(form,instructions:instructions,input:input,image:image)
    }

    private func generate(_ form:OutputForm,instructions:String,input:String,image:Data?) throws -> Data {
        try Task.checkCancellation()
        try prepare()
        #if canImport(llama)
        guard let model, let vocab = llama_model_get_vocab(model) else { throw Self.failure }
        let format = form.format
        let marker = String(cString:mtmd_default_marker())
        func safe(_ text:String) -> String {
            text.replacingOccurrences(of:marker,with:"[media]")
                .replacingOccurrences(of:"<|",with:"< |")
                .replacingOccurrences(of:"\0",with:" ")
        }
        // Only the caller's bitmap can insert a media marker. mtmd inserts
        // the model-specific vision delimiters when it tokenizes this prompt.
        let user = (image == nil ? "" : marker) + safe(input)
        let hint = (weights == .vl && form == .evidence) ? #"Use {"rows":[1,2]} or {"rows":[]}."# : format.hint
        let prompt = "<|im_start|>system\n"+safe(instructions)+"\nReturn only JSON. "+hint+"<|im_end|>\n<|im_start|>user\n"+user+"<|im_end|>\n<|im_start|>assistant\n" + weights.prefix
        guard prompt.utf8.count <= 65536 else { throw Self.tooLong }
        var params = llama_context_default_params()
        params.n_ctx = 4096
        params.n_batch = 256
        params.n_ubatch = 256
        params.n_threads = 4
        params.n_threads_batch = 4
        #if !MAC_BENCH_METAL
        params.offload_kqv = false
        params.op_offload = false
        #endif
        guard let ctx = llama_init_from_model(model,params) else { throw Self.failure }
        defer { llama_free(ctx) }
        guard let batch = llama_batch_ext_init(ctx) else { throw Self.failure }
        defer { llama_batch_ext_free(batch) }
        guard let sampler = llama_sampler_chain_init(llama_sampler_chain_default_params()) else { throw Self.failure }
        defer { llama_sampler_free(sampler) }
        guard let grammar = llama_sampler_init_grammar(vocab,format.grammar,"root") else { throw Self.failure }
        llama_sampler_chain_add(sampler,grammar)
        llama_sampler_chain_add(sampler,llama_sampler_init_greedy())
        var offset:Int32 = 0
        func decode(_ values:ArraySlice<llama_token>,last:Bool) throws {
            try Task.checkCancellation()
            llama_batch_ext_clear(batch)
            for token in values {
                let index = llama_batch_ext_add_token(batch,0,token)
                var position = offset
                guard index >= 0, llama_batch_ext_set_pos(batch,index,&position) else { throw Self.failure }
                offset += 1
            }
            guard llama_batch_ext_set_output_logits(batch,Int32(values.count-1),last),
                  llama_process(ctx,LLAMA_PROCESS_TYPE_DECODE,batch)==0 else { throw Self.failure }
        }
        if let image {
            offset = try encode(image,prompt:prompt,model:model,context:ctx)
        } else {
            var tokens = [llama_token](repeating:0,count:4096)
            let count = llama_tokenize(vocab,prompt,Int32(prompt.utf8.count),&tokens,4096,false,true)
            guard count > 0, count <= 3968 else { throw Self.tooLong }
            for start in stride(from:0,to:Int(count),by:256) {
                let end = min(start+256,Int(count))
                try decode(tokens[start..<end],last:end==count)
            }
        }
        var result = Data()
        var piece = [CChar](repeating:0,count:512)
        for _ in 0..<128 {
            try Task.checkCancellation()
            let token = llama_sampler_sample(sampler,ctx,-1)
            if llama_vocab_is_eog(vocab,token) { break }
            let n = llama_token_to_piece(vocab,token,&piece,512,0,false)
            guard n>0 else { throw Self.failure }
            piece.withUnsafeBytes { result.append(contentsOf:$0.prefix(Int(n))) }
            if result.last==125, (try? JSONSerialization.jsonObject(with:result)) != nil { return result }
            try decode([token][...],last:true)
        }
        throw Self.failure
        #else
        throw LiveIssue("Qwen is unavailable in this build.")
        #endif
    }

    #if canImport(llama)
    private func encode(_ image:Data,prompt:String,model:OpaquePointer,context:OpaquePointer) throws -> Int32 {
        let invalid = LiveIssue("Use one upright PNG or JPEG screenshot up to 12 MB and 4096 pixels per side.")
        guard image.count <= 12_000_000, image.starts(with:[0xff,0xd8,0xff]) ||
                image.starts(with:[137,80,78,71,13,10,26,10]) else { throw invalid }
        let options = mtmd_helper_init_opt_default()
        var meta = mtmd_helper_media_meta()
        let status = image.withUnsafeBytes {
            mtmd_helper_get_media_meta($0.bindMemory(to:UInt8.self).baseAddress,$0.count,options,&meta)
        }
        guard status == 0, meta.type == MTMD_HELPER_MEDIA_TYPE_IMAGE,
              (1...4096).contains(meta.width), (1...4096).contains(meta.height) else { throw invalid }
        if projector == nil {
            let file = try QwenVision.verifiedFile(projectorPath)
            try Task.checkCancellation()
            var params = mtmd_context_params_default()
            #if !(os(macOS) && MAC_BENCH_METAL)
            params.use_gpu = false
            #endif
            params.n_threads = 4
            params.warmup = false
            params.image_max_tokens = 512
            projector = mtmd_init_from_file(file.path,model,params)
        }
        guard let projector, mtmd_support_vision(projector) else { throw LiveIssue("Qwen3.5 could not load its image projector.") }
        let wrapper = image.withUnsafeBytes {
            mtmd_helper_bitmap_init_from_buf(projector,$0.bindMemory(to:UInt8.self).baseAddress,$0.count,false,options)
        }
        guard let bitmap = wrapper.bitmap else { throw invalid }
        defer { mtmd_bitmap_free(bitmap) }
        guard let chunks = mtmd_input_chunks_init() else { throw Self.failure }
        defer { mtmd_input_chunks_free(chunks) }
        var media:OpaquePointer? = bitmap
        let tokenized = prompt.withCString { bytes in
            var text = mtmd_input_text(text:bytes,text_len:prompt.utf8.count,add_special:false,parse_special:true)
            return mtmd_tokenize(projector,chunks,&text,&media,1)
        }
        guard tokenized == 0 else { throw Self.failure }
        guard mtmd_helper_get_n_tokens(chunks) <= 3968 else { throw Self.tooLong }
        try Task.checkCancellation()
        // For M-RoPE, the next text position is not the number of tokens.
        // mtmd tracks the image axes and returns the next scalar text offset.
        var next:Int32 = 0
        guard mtmd_helper_eval_chunks(projector,context,chunks,0,0,256,true,&next) == 0,
              next > 0, next == mtmd_helper_get_n_pos(chunks) else { throw Self.failure }
        return next
    }

    static let tooLong = LiveIssue("This screen is too long for Qwen. Try a smaller request.")
    static let backend:Void = {
        llama_log_set({ _,_,_ in },nil)
        mtmd_helper_log_set({ _,_,_ in },nil)
        llama_backend_init()
    }()
    static let failure = LiveIssue("Qwen couldn’t finish this step. Try a shorter request or switch models.")
    #endif
}

extension OutputForm {
    var format:(hint:String,grammar:String) {
        let string = #"""
        str ::= "\"" ([^"\\\x00-\x1F] | "\\" ["\\/])* "\""
        """#
        switch self {
        case .finalResponse:
            return (#"Use {"outcome":"...","citations":[1],"answer":"..."}."#,
            #"""
            root ::= "{\"outcome\":" str ",\"citations\":[" num ("," num)* "],\"answer\":" str "}"
            num ::= [1-9] [0-9]?
            """# + "\n" + string)
        case .step:
            return (#"Use {"action":"navigate","rows":[1],"question":""} with action navigate, wait, finish, ask or stop. IDs are one-based."#,
            #"""
            root ::= "{\"action\":\"" ("navigate" | "wait" | "finish" | "ask" | "stop") "\",\"rows\":[" (num ("," num){0,5})? "],\"question\":" str (",\"fare\":" str)? "}"
            num ::= [1-9] [0-9]? | "100"
            """# + "\n" + string)
        case .intent:
            return (#"Use {"action":"inspect","query":""} with the matching action. Copy the app name for openApp, the exact search phrase for webSearch or mapSearch, otherwise leave query empty."#,
            #"""
            root ::= "{\"action\":\"" ("openApp" | "webSearch" | "mapSearch" | "travelTime" | "inspect" | "readFares" | "unsupported") "\",\"query\":" str "}"
            """# + "\n" + string)
        case .evidence:
            return (#"Default to {"rows":[]}. Include numeric row IDs only when the visible evidence answers the question."#,
            #"""
            root ::= "{\"rows\":[" (num ("," num){0,5})? "]}"
            num ::= [1-9] [0-9]?
            """#)
        case .choice:
            return (#"Use {"label":"exact label"} or {"label":"STOP"}."#,
            #"root ::= "{\"label\":" str "}""# + "\n" + string)
        case .relevance:
            return (#"Use {"relevant":true} or {"relevant":false}."#,
            #"root ::= "{\"relevant\":" ("true" | "false") "}""#)
        }
    }
}

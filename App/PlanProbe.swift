import Foundation
import CryptoKit
import Network
import AuthenticationServices
import SwiftUI

#if DEBUG
// Compiled from frozen synthetic tasks. Only the current node goes to the model.
private struct PlanSuite: Decodable {
    static let digest = "aafcae3954560412f01290642745c11cbc20ac95195ea4b64f9c0e8539c05a2c"
    static let models = ["gpt-6.1-terra", "gpt-6.2-sol"]
    struct Node: Decodable {
        let prompt: String
        let png: String?
        let ids: [String]
        let next: [String:Node]
    }
    let policy: String
    let cases: [Node]

    static func load() throws -> Self {
        let url = URL.documentsDirectory.appendingPathComponent("plan-suite.json")
        guard let data = try? Data(contentsOf:url),
              SHA256.hash(data:data).map({ String(format:"%02x",$0) }).joined() == digest else {
            throw ProbeError("Missing or changed synthetic benchmark. Stage the original suite.")
        }
        return try JSONDecoder().decode(Self.self, from:data)
    }

    struct Step: Codable {
        let model:String
        let index:Int
        let pick:String
        let ms:Int
        let inputTokens, outputTokens:Int?
    }
    struct Run: Codable {
        let suite: String
        let run: UUID
        var steps: [Step]
    }

    @MainActor
    func run(token:String, progress:(String)->Void) async throws {
        let app = UIApplication.shared
        let old = app.isIdleTimerDisabled
        app.isIdleTimerDisabled = true
        defer { app.isIdleTimerDisabled = old }
        let output = URL.documentsDirectory.appendingPathComponent("plan-benchmark.json")
        var run = Run(suite:Self.digest, run:UUID(), steps:[])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // Serial calls for timing. Alternate which model goes first for each case.
        for (index,root) in cases.enumerated() {
            for model in index.isMultiple(of:2) ? Self.models : Array(Self.models.reversed()) {
                var node:Node? = root
                while let current = node {
                    try Task.checkCancellation()
                    guard run.steps.count < 180 else { throw ProbeError("Request limit reached.") }
                    progress("Case \(index+1)/\(cases.count) · \(model) · \(run.steps.count) calls done")
                    var input:[Object] = [["type":"input_text","text":current.prompt]]
                    if let png = current.png {
                        input.append(["type":"input_image","image_url":"data:image/png;base64," + png])
                    }
                    let start = ProcessInfo.processInfo.systemUptime
                    let result = try await PlanAPI.infer(model, token:token, content:input, instructions:policy)
                    let ms = Int(((ProcessInfo.processInfo.systemUptime-start)*1000).rounded())
                    let pick = current.ids.contains(result.text) ? result.text : "invalid"
                    run.steps.append(Step(model:model,index:index,pick:pick,ms:ms,
                                          inputTokens:result.inputTokens,outputTokens:result.outputTokens))
                    try encoder.encode(run).write(to:output,options:.atomic)
                    node = current.next[pick]
                }
            }
        }
        progress("Benchmark complete · \(run.steps.count) calls")
    }
}

#endif

@MainActor
private final class PlanCheck: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published var status = "Ready"
    @Published var connected = SolSession.connected
    let diagnostic: Bool
    init(diagnostic:Bool = false) { self.diagnostic = diagnostic }

    @Published var models = [String]()
    @Published var busy = false
    @Published var benchmark = CommandLine.arguments.contains("--bench-plan")
    private var listener: NWListener?
    private var browser: ASWebAuthenticationSession?
    private var job: Task<Void,Never>?
    private var attempt = UUID()
    private let defaults = UserDefaults.standard
    private var client: String? { defaults.string(forKey: "planProbe.client") }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first!
    }

    func report(_ text: String) {
        status = text
        guard diagnostic else { return }
        // Fixed stages and public model slugs only. Never export callbacks, claims or tokens.
        let file = URL.documentsDirectory.appendingPathComponent("plan-check.txt")
        try? ([attempt.uuidString, text] + models).joined(separator:"\n").write(to:file, atomically:true, encoding:.utf8)
    }

    func cancel() {
        attempt = UUID()
        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil
        job?.cancel()
        job = nil
        busy = false
    }

    func start() {
        cancel()
        busy = true
        models = []
        report("Preparing sign-in")
        let current = attempt
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        do {
            let server = try NWListener(using: params)
            listener = server
            let state = randomString(), nonce = randomString(), verifier = randomString()
            server.stateUpdateHandler = { [weak self] phase in
                Task { @MainActor in
                    guard let self, self.attempt == current, let active = self.listener else { return }
                    switch phase {
                    case .ready:
                        guard let port = active.port else { self.fail("No callback port."); return }
                        self.signIn(port.rawValue, state:state, nonce:nonce, verifier:verifier)
                    case .failed: self.fail("Couldn’t start the local callback.")
                    default: break
                    }
                }
            }
            server.newConnectionHandler = { [weak self] connection in
                connection.start(queue:.main)
                Self.readRequest(connection, bytes: Data()) { [weak self] target in
                    Task { @MainActor in
                        guard let self, current == self.attempt, let port = self.listener?.port,
                              let parts = URLComponents(string:target), parts.path == "/auth/callback",
                              parts.host == nil, parts.scheme == nil, let items = parts.queryItems else { return }
                        func param(_ name:String) -> String? {
                            let matches = items.filter { $0.name == name }
                            return matches.count == 1 ? matches[0].value : nil
                        }
                        guard param("state") == state else { return }
                        guard param("error") == nil, let code = param("code"), !code.isEmpty,
                              let id = param("client_id") ?? self.client, !id.isEmpty,
                              id != "dynamic_agent_client", self.client == nil || id == self.client else {
                            self.fail("Plan sign-in declined or incomplete."); return
                        }
                        self.listener?.cancel()
                        self.listener = nil
                        self.browser?.cancel()
                        self.browser = nil
                        self.job?.cancel()
                        self.job = Task {
                            do {
                                try await self.verify(code, id:id, nonce:nonce, verifier:verifier, port:port.rawValue)
                            } catch {
                                guard current == self.attempt else { return }
                                let reason = (error as? ProbeError)?.message ?? "Network error (\((error as NSError).code))"
                                self.fail(self.status + " · " + reason)
                            }
                        }
                    }
                }
            }
            server.start(queue:.main)
            job = Task {
                try? await Task.sleep(for:.seconds(300))
                if !Task.isCancelled, current == attempt { fail("Sign-in timed out.") }
            }
        } catch { fail("Local callback unavailable.") }
    }

    private nonisolated static func readRequest(_ connection:NWConnection, bytes:Data,
                                               accept:@escaping @Sendable (String)->Void) {
        connection.receive(minimumIncompleteLength:1, maximumLength:8192) { chunk,_,ended,error in
            let data = bytes + (chunk ?? Data())
            guard error == nil, data.count <= 16384 else { connection.cancel(); return }
            guard let line = String(decoding:data,as:UTF8.self).components(separatedBy:"\r\n").first,
                  data.contains(10) else {
                if ended { connection.cancel() } else { readRequest(connection, bytes:data, accept:accept) }
                return
            }
            let words = line.split(separator:" ")
            guard words.count == 3, words[0] == "GET" else { connection.cancel(); return }
            let reply = "HTTP/1.1 200 OK\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\nContent-Type: text/plain\r\n\r\nReturn to ios-use to see the result."
            connection.send(content:Data(reply.utf8), completion:.contentProcessed { _ in connection.cancel() })
            accept(String(words[1]))
        }
    }

    private func fail(_ error: String) {
        cancel()
        report(error)
    }

    private func redirect(_ port:UInt16) -> String { "http://127.0.0.1:\(port)/auth/callback" }

    private func signIn(_ port:UInt16, state:String, nonce:String, verifier:String) {
        let host = defaults.string(forKey:"planProbe.host") ?? "urn:uuid:" + UUID().uuidString.lowercased()
        defaults.set(host,forKey:"planProbe.host")
        var fields = [
            "client_id": client ?? "dynamic_agent_client", "ext_agent_host_id":host, "response_type":"code",
            "redirect_uri":redirect(port), "scope":"openid profile email offline_access resource.invoke chatgpt.tokens.use.direct",
            "resource":PlanAPI.resource, "state":state, "nonce":nonce, "code_challenge_method":"S256",
            "code_challenge":Data(SHA256.hash(data:Data(verifier.utf8))).urlBase64
        ]
        if client == nil { fields["agent_name_hint"] = "ios-use" }
        let url = URL(string:PlanAPI.auth + "/api/accounts/authorize?" + query(fields))!
        let current = attempt
        // The personal-project flow redirects to the loopback listener, not a custom URL scheme.
        let session = ASWebAuthenticationSession(url:url,callbackURLScheme:nil) { [weak self] _,_ in
            Task { @MainActor in
                if let self, self.attempt == current, self.listener != nil { self.fail("Sign-in closed.") }
            }
        }
        session.presentationContextProvider = self
        browser = session
        report("Waiting for ChatGPT approval")
        if !session.start() { fail("Couldn’t open sign-in.") }
    }

    private func verify(_ code:String, id:String, nonce:String, verifier:String, port:UInt16) async throws {
        report("Exchanging sign-in code")
        let body = query(["grant_type":"authorization_code","client_id":id,"redirect_uri":redirect(port),
                          "code":code,"code_verifier":verifier,"resource":PlanAPI.resource])
        let tokens = try object(await PlanAPI.request(PlanAPI.auth + "/api/accounts/oauth/token",body:Data(body.utf8)))
        report("Checking identity")
        let keys = try object(await PlanAPI.request(PlanAPI.auth + "/.well-known/jwks.json"))
        guard let jwt = tokens["id_token"] as? String, let list = keys["keys"] as? [Object] else {
            throw ProbeError("Missing identity or keys.")
        }
        let identity = try subject(jwt,client:id,nonce:nonce,keys:list)
        if let previous = defaults.string(forKey:"planProbe.identity"), previous != identity {
            throw ProbeError("Account mismatch.")
        }
        defaults.set(id,forKey:"planProbe.client")
        defaults.set(identity,forKey:"planProbe.identity")
        guard let scope = tokens["scope"] as? String, scope.split(separator:" ").contains("chatgpt.tokens.use.direct"),
              let token = tokens["access_token"] as? String, !token.isEmpty else {
            throw ProbeError("Signed in without plan access.")
        }
        report("Plan granted · loading models")
        let catalog = try object(await PlanAPI.request(PlanAPI.resource + "/models",token:token))
        models = (catalog["models"] as? [Object] ?? []).compactMap { item in
            guard item["visibility"] as? String == "list", let slug = item["slug"] as? String,
                  slug.range(of:"^[a-zA-Z0-9._-]{1,80}$",options:.regularExpression) != nil else { return nil }
            return slug
        }
        if !diagnostic {
            guard models.contains(SolRunner.model) else { throw ProbeError("GPT-6.2 Sol is unavailable on this plan.") }
            try Task.checkCancellation()
            try SolSession.save(SolSession(tokens:tokens,client:id,identity:identity))
            #if DEBUG
            if CommandLine.arguments.contains("--connect-sol"), SolSession.connected {
                try? "sol connected".write(to:URL.documentsDirectory.appendingPathComponent("sol-connection.txt"),atomically:true,encoding:.utf8)
            }
            #endif
            report("Connected to GPT-6.2 Sol")
            busy = false
            connected = true
            return
        }
        #if DEBUG
        if benchmark {
            guard PlanSuite.models.allSatisfy(models.contains) else { throw ProbeError("Both models are required.") }
            try await PlanSuite.load().run(token:token,progress:report)
            busy = false
            return
        }
        guard let selected = ["gpt-6.1-terra","gpt-6.2-sol","gpt-6-luna","gpt-6.3-astra"].first(where:models.contains) else {
            throw ProbeError("No preferred model listed.")
        }
        report(selected + " · checking text")
        try await PlanAPI.check(selected, token:token)
        report(selected + " · text passed · checking image")
        let png = UIGraphicsImageRenderer(size:CGSize(width:128,height:96)).pngData { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x:0,y:0,width:64,height:96))
            UIColor.blue.setFill()
            ctx.fill(CGRect(x:64,y:0,width:64,height:96))
        }
        try await PlanAPI.check(selected,token:token,image:png)
        report(selected + " · plan, text and image passed")
        busy = false
        #endif
    }
}

#if DEBUG
struct PlanProbe: View {
    @StateObject private var check = PlanCheck(diagnostic:true)
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Benchmark Terra and Sol",isOn:$check.benchmark).disabled(check.busy)
                    if check.benchmark {
                        Text("44 synthetic cases per model. Up to 180 requests using your ChatGPT allowance. Keep this screen open for several minutes. Tap Done to stop.")
                    } else {
                        Text("Sign in to list models and run two small tests using your ChatGPT allowance.")
                    }
                    Text("No phone content is sent. Keep app credit use off in ChatGPT Settings → Usage to avoid extra costs.")
                    Button("Continue with ChatGPT") { check.start() }.disabled(check.busy)
                }
                Section("Verification") {
                    Text(check.status)
                    if check.busy { ProgressView() }
                    ForEach(check.models,id: \.self) { Text($0).font(.system(.body,design:.monospaced)) }
                }
            }
            .navigationTitle("Check ChatGPT access")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }.onDisappear { check.cancel() }
    }
}
#endif

struct ChatGPTAccount: View {
    @ObservedObject var agent:LiveAgent
    @StateObject private var account = PlanCheck()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("GPT-6.2 Sol",systemImage:"cloud")
                        .font(.headline)
                    Text("Sol uses your ChatGPT plan. Requests can include previous answers, visible screen text, control positions and web excerpts.")
                    Text("Choose Apple Intelligence or Qwen in the model menu to keep inference on this iPhone.")
                }
                Section {
                    Toggle("Allow full screenshots",isOn:$agent.shareScreens)
                        .accessibilityIdentifier("settings.screens")
                } header: {
                    Text("Screen sharing with Sol")
                } footer: {
                    Text("During app exploration and ride previews, Sol automatically receives full screenshots when this is on. Screens may include notifications, locations and payment details. Turn this off to share only accessibility text and control positions.")
                }
                Section {
                    if account.connected {
                        Button("Sign out of ChatGPT",role:.destructive) {
                            account.busy = true
                            account.status = "Signing out…"
                            Task {
                                defer { account.busy = false }
                                do {
                                    let revoked = try await SolRunner.shared.signOut()
                                    UserDefaults.standard.removeObject(forKey:"sol.screenApps")
                                    account.connected = false
                                    account.status = revoked ? "Signed out" : "Signed out here. Remote sign-out was not confirmed. Disconnect ios-use in ChatGPT Settings."
                                } catch { account.status = "Couldn’t sign out. Unlock this phone and try again." }
                            }
                        }
                    } else {
                        Button("Continue with ChatGPT") { account.start() }
                    }
                    if account.status != "Ready" { Text(account.status).foregroundStyle(.secondary) }
                    if account.busy { ProgressView() }
                } footer: {
                    Text("Your session is saved in Keychain. Manage plan limits and credit use in ChatGPT Settings → Usage.")
                }.disabled(account.busy)
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .onChange(of:account.connected) { _,connected in
                if connected { agent.selectModel(.sol); dismiss() }
            }
        }
        .onDisappear { account.cancel() }
    }
}

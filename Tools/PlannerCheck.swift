import Foundation

@main enum Check {
    static func main() async {
        let pages = SampleWorld.pages
        let queries = CommandLine.arguments.count > 1 ? Array(CommandLine.arguments.dropFirst()) : SampleWorld.examples
        print("Fictional screens • Apple on-device model")
        for query in queries {
            let start = Date()
            let outcome = await Explorer(AppleSelector()).explore(query) { pages[$0] }
            print(query, "took", String(format: "%.2fs", Date().timeIntervalSince(start)))
            print(outcome.steps)
            for finding in outcome.findings { print(finding.source, finding.text) }
            if let name = outcome.minimum(in: pages) { print("Lowest •",name) }
            if let stop = outcome.stop { print("Stopped •",stop) }
        }
    }
}

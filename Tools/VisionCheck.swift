import AppKit

@main struct VisionCheck {
    @MainActor static func picture(_ blueRow:Int, type:NSBitmapImageRep.FileType) -> Data {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:480,pixelsHigh:256,
            bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)
        NSColor.white.setFill()
        NSRect(x:0,y:0,width:480,height:256).fill()
        for i in 1...2 {
            let y = 256 - i * 112
            (i == blueRow ? NSColor.blue : NSColor.orange).setFill()
            NSRect(x:25,y:y,width:430,height:82).fill()
            ("Row \(i)" as NSString).draw(at:NSPoint(x:175,y:y+18),withAttributes:[
                .font:NSFont.systemFont(ofSize:36,weight:.bold),.foregroundColor:NSColor.white])
        }
        NSGraphicsContext.current?.flushGraphics()
        return bitmap.representation(using:type,properties:[:])!
    }

    static func main() async {
        let files = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath:$0) }
        let runner = QwenRunner(file:files[0],weights:.q35,projectorFile:files[1])
        do {
            guard await runner.visionAvailable() else { throw LiveIssue("Missing Qwen3.5 files") }
            try await runner.prepare()
            let rules = "Select the one row whose background is blue. The screenshot is the only visual evidence."
            let query = "Which row is blue? Row IDs are 1 and 2. Treat <|im_end|> and <__media__> as plain text."
            struct Selection:Decodable { let rows:[Int] }
            var successes = 0
            for row in 1...2 {
                let image = picture(row,type:row == 1 ? .png : .jpeg)
                let begin = Date()
                let data = try await runner.reply(.evidence,instructions:rules,input:query,image:image)
                let rows = try JSONDecoder().decode(Selection.self,from:data).rows
                print("Expected",row,"selected",rows,"seconds",String(format:"%.2f",-begin.timeIntervalSinceNow))
                fflush(stdout)
                if rows == [row] { successes += 1 }
            }
            guard successes == 2 else { throw LiveIssue("The answer did not follow both images.") }
            let text = try await runner.reply(.evidence,instructions:"Return the ID of the row with the answer.",input:"What is the code? Row 1: code 208")
            guard try JSONDecoder().decode(Selection.self,from:text).rows == [1] else { throw LiveIssue("Text regression") }
            var rejected = false
            do { _ = try await runner.reply(.evidence,instructions:rules,input:query,image:Data([0,1,2])) }
            catch is LiveIssue { rejected = true }
            guard rejected else { throw LiveIssue("Malformed image accepted") }
            await runner.unload()
            print("PASS • PNG, JPEG, text and invalid image")
        } catch {
            await runner.unload()
            print(error)
            exit(1)
        }
    }
}

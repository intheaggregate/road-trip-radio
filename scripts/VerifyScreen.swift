import Foundation
import Vision

let image = URL(fileURLWithPath:CommandLine.arguments[1])
let request = VNRecognizeTextRequest()
request.recognitionLevel = .accurate
try VNImageRequestHandler(url:image,options:[:]).perform([request])
let words = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
let compact = words.joined().lowercased().filter(\.isLetter)
if CommandLine.arguments.dropFirst(2).first == "songbook" {
    guard compact.contains("usethiscommunitysongbook"), compact.contains("usethissongbook"), compact.contains("cancel") else {
        print("Songbook confirmation not visible. Recognized text: " + words.joined(separator:" | "))
        exit(1)
    }
    print("Verified the invitation opened the Songbook confirmation.")
    exit(0)
}
guard compact.contains("loginwithspotify"), compact.contains("demodrive"),
      compact.contains("roadtripradio") || compact.contains("planadrive") else {
    print("Drive screen not visible. Recognized text: " + words.joined(separator:" | "))
    exit(1)
}
print("Verified the Drive screen, Spotify connection button, and bundled soundtrack preview.")

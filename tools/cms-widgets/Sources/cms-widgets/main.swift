import CmsWidgetsWriter
import Foundation
import RipulAgent

let usage = """
usage: cms-widgets <site> --out <file.swift> (--app-group <id> | --app-group-key <key>) [--style Light|Dark] [--check]
  <site>            a site key with --origin <origin>, or a file holding the site as /v1/site-key/validate answers it
  --app-group       the App Group the app and its extension share
  --app-group-key   the extension's Info.plist key that holds it, when it differs between builds
  --style           the app's UIUserInterfaceStyle, when it has only one
  --check           write nothing: exit 1 if the site's widgets need a new build
"""

func stop(_ message: String, code: Int32 = 2) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

var values: [String: String] = [:], checking = false, site: String?
var arguments = CommandLine.arguments.dropFirst()
while let next = arguments.popFirst() {
    if next == "--check" { checking = true } else if next.hasPrefix("--") {
        guard let value = arguments.popFirst() else { stop(usage) }
        values[next] = value
    } else { site = next }
}
guard let site, let out = values["--out"] else { stop(usage) }
let group: CmsWidgetsWriter.AppGroup
if let id = values["--app-group"] { group = .id(id) } else if let key = values["--app-group-key"] { group = .infoKey(key) } else { stop(usage) }

do {
    let data: Data
    if let origin = values["--origin"] {
        let answer = await SiteKeyValidator.validate(siteKey: site, baseURL: AgentConfiguration.defaultBaseURL, origin: origin)
        guard let json = answer.configJSON else { stop("The site key was refused for \(origin).") }
        data = Data(json.utf8)
    } else {
        data = try Data(contentsOf: URL(fileURLWithPath: site))
    }
    let writer = try CmsWidgetsWriter(site: data, style: values["--style"])
    let file = URL(fileURLWithPath: out), beside = file.deletingLastPathComponent().appendingPathComponent(CmsWidgetsWriter.controlsFile)
    var files = [(file, try writer.swift(appGroup: group))]
    if let controls = writer.controls { files.append((beside, controls)) }
    for (file, swift) in files {
        let before = try? String(contentsOf: file, encoding: .utf8)
        if checking {
            guard before.map(CmsWidgetsWriter.fixed) == CmsWidgetsWriter.fixed(swift) else {
                stop("The site's widgets have changed in a way only a new build can show. Run this without --check, then release the app.", code: 1)
            }
            print("\(file.lastPathComponent) has every name, size and setting the site has.")
        } else if before == swift {
            print("\(file.lastPathComponent) is already up to date.")
        } else {
            try Data(swift.utf8).write(to: file)
            print("Wrote \(file.path).")
        }
    }
} catch {
    stop(error.localizedDescription)
}

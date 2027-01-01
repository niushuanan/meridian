import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testAntigravityQuota() async throws {
        let root = Self.scratch.appending(path: UUID().uuidString)
        let bin = root.appending(path: ".local/bin")
        let cli = root.appending(path: ".gemini/antigravity-cli")
        let file = cli.appending(path: "antigravity-oauth-token")
        let unified = cli.appending(path: "antigravity-oauth-token-unified")
        let marker = cli.appending(path: "antigravity-oauth-token-unified-session")
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        for path in [bin, cli] { try fm.createDirectory(at: path, withIntermediateDirectories: true) }
        let output = #"""
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
          {"name":"Gemini Models","buckets":[
            {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.4,"reset_time":"2030-01-01T00:00:00Z"},
            {"id":"gemini-5h","window":"5h","remaining_fraction":0,"reset_time":"1970-01-01T00:00:00Z"}]},
          {"name":"Claude and GPT models","buckets":[{"id":"3p-5h","window":"5h","remaining_fraction":0.8},
            {"id":"unused","remaining_fraction":1}]}]}}}
        """#
        let program = bin.appending(path: "agy")
        let script = #"""
        #!/usr/bin/python3 -B
        import os, sys, pathlib
        root = pathlib.Path(__file__).resolve().parents[2]
        home = pathlib.Path(os.environ['HOME'])
        assert sys.argv[1:] == ['usage', '--json'] and home == pathlib.Path.cwd() and home != root
        assert os.environ['AGY_CLI_FORCE_FILE_TOKEN_STORAGE'] == '1'
        assert os.environ['AGY_CLI_DISABLE_AUTO_UPDATE'] == 'true'
        assert 'GEMINI_HOME' not in os.environ and 'GOOGLE_API_KEY' not in os.environ
        file = '.gemini/antigravity-cli/antigravity-oauth-token'
        if (home / (file + '-unified-session')).exists():
            assert not (home / file).exists()
            file += '-unified'
            assert (home / file).read_text() == 'unified'
        else:
            assert (home / file).read_text() == 'original'
        assert (home / file).stat().st_mode & 0o777 == 0o600
        (root / 'temp').write_text(str(home))
        (home / file).write_text('refreshed')
        if (root / 'replace').exists(): (root / file).write_text('changed')
        print('''\#(output)''')
        """#
        try script.write(to: program, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program.path)
        let probe = AntigravityQuota(profile: root, scratch: root)!
        try PrivateFile.replace(file, with: Data("original".utf8))
        let limits = try await probe.read()
        equal(limits.map(\.remaining), [40, 0, 80])
        equal(limits.map(\.family), ["Gemini", "Gemini", "Claude and GPT"])
        equal(limits.map(\.window), ["7 天", "5 小时", "5 小时"])
        equal(limits.first?.reset?.timeIntervalSince1970, 1_893_456_000)
        equal(limits[1].reset, nil)
        equal(try PrivateFile.read(file), Data("original".utf8))
        try PrivateFile.replace(unified, with: Data("unified".utf8))
        try PrivateFile.replace(marker, with: Data())
        equal(try await probe.read(), limits)
        try Data().write(to: root.appending(path: "replace"))
        do {
            _ = try await probe.read()
            preconditionFailure("A changed credential must invalidate the reading")
        } catch let error as Problem { try require(error.localizedDescription.contains("登录已变化"), "Wrong quota error") }
        let temp = try String(contentsOf: root.appending(path: "temp"), encoding: .utf8)
        equal(fm.fileExists(atPath: temp), false)
        print("PASS Antigravity · isolated HOME, active login, quota groups, credential change and cleanup")
    }
}

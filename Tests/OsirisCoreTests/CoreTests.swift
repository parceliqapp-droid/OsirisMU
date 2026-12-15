import XCTest
@testable import OsirisCore

final class ANSITests: XCTestCase {
    func testBasicColorsAndReset() {
        var p = ANSIParser()
        let line = p.parse("\u{1B}[1;31mRed\u{1B}[0m plain")
        XCTAssertEqual(line.text, "Red plain")
        XCTAssertEqual(line.runs.count, 2)
        XCTAssertEqual(line.runs[0].style.foreground, .ansi(1))
        XCTAssertTrue(line.runs[0].style.bold)
        XCTAssertEqual(line.runs[1].style, TextStyle())
    }

    func testStyleCarriesAcrossLines() {
        var p = ANSIParser()
        _ = p.parse("\u{1B}[32mgreen starts")
        let second = p.parse("still green")
        XCTAssertEqual(second.runs.first?.style.foreground, .ansi(2))
    }

    func test256AndTruecolor() {
        var p = ANSIParser()
        let l = p.parse("\u{1B}[38;5;208mA\u{1B}[48;2;10;20;30mB\u{1B}[38:2::1:2:3mC")
        XCTAssertEqual(l.runs[0].style.foreground, .palette(208))
        XCTAssertEqual(l.runs[1].style.background, .rgb(10, 20, 30))
        XCTAssertEqual(l.runs[2].style.foreground, .rgb(1, 2, 3))
    }

    func testBrightAndUnknownSequencesStripped() {
        var p = ANSIParser()
        let l = p.parse("\u{1B}[2J\u{1B}[95mhi\u{1B}[K")
        XCTAssertEqual(l.text, "hi")
        XCTAssertEqual(l.runs[0].style.foreground, .ansi(13))
    }

    func testOSC8Hyperlink() {
        var p = ANSIParser()
        let l = p.parse("see \u{1B}]8;;https://example.com\u{07}here\u{1B}]8;;\u{07} ok")
        XCTAssertEqual(l.text, "see here ok")
        XCTAssertEqual(l.runs.first(where: { $0.text == "here" })?.link, "https://example.com")
    }

    func testLinkDetection() {
        var l = StyledLine(plain: "Visit https://example.org/wiki, then www.test.com.")
        LinkDetector.linkify(&l)
        let links = l.runs.compactMap(\.link)
        XCTAssertEqual(links, ["https://example.org/wiki", "https://www.test.com"])
        XCTAssertEqual(l.text, "Visit https://example.org/wiki, then www.test.com.")
    }
}

final class PatternTests: XCTestCase {
    func testWildcard() {
        let cp = Pattern("* pages: *", kind: .wildcard).compile()!
        let m = cp.firstMatch(in: "Bob pages: hello there")!
        XCTAssertEqual(m.captures[1], "Bob")
        XCTAssertEqual(m.captures[2], "hello there")
        XCTAssertNil(cp.firstMatch(in: "nothing here"))
    }

    func testContainsEscapesRegexCharacters() {
        let cp = Pattern("[OOC]").compile()!
        XCTAssertTrue(cp.matches("<OOC> [ooc] Bob says hi"))
        XCTAssertFalse(cp.matches("O"))
    }

    func testVariables() {
        let ctx = VariableContext(values: ["world.character": "Jeanne"], captures: ["all", "one"], rest: "a b")
        XCTAssertEqual(ctx.expand("hi %{world.character}, $1 / $* / %{regexp.0} / %{world.character:3} $$"),
                       "hi Jeanne, one / a b / all / Jea $")
        XCTAssertEqual(ctx.expand("%{datetime.year}").count, 4)
    }
}

final class SessionTests: XCTestCase {
    func world() -> World {
        var w = World(name: "Firan", host: "example.org", port: 4201, kind: .mush, character: "Jeanne")
        w.localEcho = true
        return w
    }

    func outputs(_ events: [SessionEvent]) -> [OutputLine] {
        events.compactMap { if case .output(let o) = $0 { return o } else { return nil } }
    }

    func sent(_ events: [SessionEvent]) -> [Data] {
        events.compactMap { if case .send(let d) = $0 { return d } else { return nil } }
    }

    func sentText(_ events: [SessionEvent]) -> [String] {
        sent(events).map { String(decoding: $0, as: UTF8.self) }
    }

    func testLoginOnConnect() {
        let s = SessionEngine(world: world())
        s.password = "secret"
        let ev = s.didConnect()
        XCTAssertEqual(sentText(ev), ["connect Jeanne secret\r\n"])
    }

    func testLinesSplitAcrossChunks() {
        let s = SessionEngine(world: world())
        _ = s.didConnect()
        var ev = s.receive(Data("Hello, wo".utf8))
        XCTAssertTrue(outputs(ev).isEmpty)
        ev = s.receive(Data("rld\r\nSecond".utf8))
        XCTAssertEqual(outputs(ev).map(\.text), ["Hello, world"])
        // Partial UTF-8 character split between packets.
        let bytes = Array(" café\r\n".utf8)
        ev = s.receive(Data(bytes[0..<4]))
        ev += s.receive(Data(bytes[4...]))
        XCTAssertEqual(outputs(ev).map(\.text), ["Second café"])
    }

    func testPromptWithGA() {
        let s = SessionEngine(world: world())
        let ev = s.receive(Data(Array("HP: 10> ".utf8) + [Telnet.IAC, Telnet.GA]))
        let o = outputs(ev)
        XCTAssertEqual(o.first?.text, "HP: 10> ")
        XCTAssertTrue(o.first?.isPrompt ?? false)
    }

    func testPartialLineFlushAsPrompt() {
        let s = SessionEngine(world: world())
        _ = s.receive(Data("Password: ".utf8))
        let ev = s.flushPartialLine()
        guard case .prompt(let p)? = ev.first else { return XCTFail() }
        XCTAssertEqual(p?.text, "Password: ")
    }

    func testNegotiation() {
        let s = SessionEngine(world: world())
        let ev = s.receive(Data([Telnet.IAC, Telnet.DO, 31, Telnet.IAC, Telnet.WILL, 1, Telnet.IAC, Telnet.DO, 99]))
        let d = sent(ev)
        XCTAssertTrue(d.contains(Data([Telnet.IAC, Telnet.WILL, 31])))
        XCTAssertTrue(d.contains(Data([Telnet.IAC, Telnet.SB, 31, 0, 100, 0, 40, Telnet.IAC, Telnet.SE])))
        XCTAssertTrue(d.contains(Data([Telnet.IAC, Telnet.DO, 1])))
        XCTAssertTrue(d.contains(Data([Telnet.IAC, Telnet.WONT, 99])))
        XCTAssertTrue(ev.contains { if case .localEchoAllowed(false) = $0 { return true }; return false })
        // Repeating WILL ECHO must not loop.
        XCTAssertTrue(sent(s.receive(Data([Telnet.IAC, Telnet.WILL, 1]))).isEmpty)
    }

    func testTTYPECycle() {
        let s = SessionEngine(world: world())
        _ = s.receive(Data([Telnet.IAC, Telnet.DO, 24]))
        var names: [String] = []
        for _ in 0..<4 {
            let d = sent(s.receive(Data([Telnet.IAC, Telnet.SB, 24, 1, Telnet.IAC, Telnet.SE])))
            names.append(String(decoding: d[0].dropFirst(4).dropLast(2), as: UTF8.self))
        }
        XCTAssertEqual(names, ["OSIRISMU", "XTERM-256COLOR", "MTTS 269", "MTTS 269"])
    }

    func testGMCPAndMSDP() {
        let s = SessionEngine(world: world())
        var ev = s.receive(Data([Telnet.IAC, Telnet.WILL, 201]))
        XCTAssertTrue(sentText(ev).contains { $0.contains("Core.Hello") })
        ev = s.receive(Data([Telnet.IAC, Telnet.SB, 201] + Array(#"Char.Vitals {"hp":10}"#.utf8) + [Telnet.IAC, Telnet.SE]))
        guard case .gmcp(let pkg, let json)? = ev.first else { return XCTFail() }
        XCTAssertEqual(pkg, "Char.Vitals")
        XCTAssertEqual(json, #"{"hp":10}"#)

        var msdp: [UInt8] = [1]
        msdp += Array("HEALTH".utf8)
        msdp += [2]
        msdp += Array("42".utf8)
        msdp += [1]
        msdp += Array("ROOM".utf8)
        msdp += [2, 3, 1]
        msdp += Array("NAME".utf8)
        msdp += [2]
        msdp += Array("Hall".utf8)
        msdp += [4]
        ev = s.receive(Data([Telnet.IAC, Telnet.SB, 69] + msdp + [Telnet.IAC, Telnet.SE]))
        let vars = ev.compactMap { e -> (String, MSDPValue)? in if case .msdp(let n, let v) = e { return (n, v) }; return nil }
        XCTAssertEqual(vars.count, 2)
        XCTAssertEqual(vars[0].1, .string("42"))
        XCTAssertEqual(vars[1].1, .table(["NAME": .string("Hall")]))
    }

    func testMCCP2() {
        let s = SessionEngine(world: world())
        var ev = s.receive(Data([Telnet.IAC, Telnet.WILL, 86]))
        XCTAssertTrue(sent(ev).contains(Data([Telnet.IAC, Telnet.DO, 86])))
        let compressed = Deflate.compress(Array("Compressed hello\r\nSecond line\r\n".utf8))
        // Start marker and the first compressed bytes arrive in the same packet.
        let packet = Data([Telnet.IAC, Telnet.SB, 86, Telnet.IAC, Telnet.SE] + compressed.prefix(5))
        ev = s.receive(Data("before\r\n".utf8) + packet)
        ev += s.receive(Data(compressed.dropFirst(5)) + Data("after end\r\n".utf8))
        XCTAssertEqual(outputs(ev).map(\.text), ["before", "Compressed hello", "Second line", "after end"])
    }

    func testHighlightsSpawnsAndTriggers() {
        var w = world()
        w.highlights = [Highlight(pattern: Pattern("Jeanne"), style: HighlightStyle(foreground: .ansi(3), bold: true))]
        w.spawns = [SpawnConfig(name: "Public", patterns: [Pattern("<Public> *", kind: .wildcard)],
                                exceptions: [Pattern("has connected")], prefix: "+pub ")]
        w.triggers = [
            Trigger(name: "page", pattern: Pattern("* pages: *", kind: .wildcard),
                    actions: [.notify("Page from $1"), .copyToSpawn("Pages")]),
            Trigger(name: "spam", pattern: Pattern("SPAM"), actions: [.gag]),
            Trigger(name: "auto", pattern: Pattern(#"^(\w+) waves\.$"#, kind: .regex), actions: [.send("wave $1")]),
        ]
        let s = SessionEngine(world: w)
        let ev = s.receive(Data("Hi Jeanne!\r\n<Public> Bob: yo\r\n<Public> Ann has connected.\r\nBob pages: hi\r\nSPAM\r\nAnn waves.\r\n".utf8))
        let o = outputs(ev)
        XCTAssertEqual(o.count, 6)
        XCTAssertTrue(o[0].highlighted)
        XCTAssertEqual(o[0].line.runs.first { $0.text == "Jeanne" }?.style.foreground, .ansi(3))
        XCTAssertEqual(o[1].spawns, ["Public"])
        XCTAssertFalse(o[1].showInMain)
        XCTAssertEqual(o[2].spawns, [])
        XCTAssertEqual(o[3].spawns, ["Pages"])
        XCTAssertTrue(ev.contains { if case .notify(_, let body) = $0 { return body == "Page from Bob" }; return false })
        XCTAssertFalse(o[4].showInMain)
        XCTAssertTrue(sentText(ev).contains("wave Ann\r\n"))

        // Typing in a spawn adds its prefix.
        let input = s.submit("hello all", spawn: "Public")
        XCTAssertEqual(sentText(input), ["+pub hello all\r\n"])
    }

    func testAliasesAndCommands() {
        var w = world()
        w.aliases = [
            Alias(command: "tt", expansion: "think $*"),
            Alias(command: "both", expansion: "say $*\npose nods"),
            Alias(pattern: Pattern("loop", kind: .wildcard), expansion: "loop"),
        ]
        let s = SessionEngine(world: w)
        XCTAssertEqual(sentText(s.submit("tt hello there")), ["think hello there\r\n"])
        XCTAssertEqual(sentText(s.submit("both hi")), ["say hi\r\n", "pose nods\r\n"])
        XCTAssertEqual(sentText(s.submit("//slash")), ["/slash\r\n"])
        let loop = s.submit("loop")
        XCTAssertTrue(outputs(loop).contains { $0.kind == .error })
        let wait = s.submit("/wait 2 say later")
        guard case .runLater(let t, let cmd, _)? = wait.first else { return XCTFail() }
        XCTAssertEqual(t, 2)
        XCTAssertEqual(cmd, "say later")
        XCTAssertTrue(outputs(s.submit("/nosuch")).first?.kind == .error)
        _ = s.submit("/set worldtemp.x 5")
        XCTAssertEqual(s.variable("worldtemp.x"), "5")
    }

    func testIACEscapedOnSend() {
        var w = world()
        w.encoding = .latin1
        w.localEcho = false
        let s = SessionEngine(world: w)
        XCTAssertEqual(sent(s.submit("ÿ")), [Data([255, 255, 13, 10])])
    }

    func testMCPNegotiationAndEdit() {
        var w = world()
        w.kind = .moo
        let s = SessionEngine(world: w)
        var ev = s.receive(Data("#$#mcp version: 2.1 to: 2.1\r\n".utf8))
        XCTAssertTrue(outputs(ev).isEmpty)
        let lines = sentText(ev)
        XCTAssertEqual(lines.count, 4)
        let key = lines[0].components(separatedBy: " ")[2]
        let edit = """
        #$#dns-org-mud-moo-simpleedit-content \(key) reference: #12.desc name: "Room description" type: string content*: "" _data-tag: 77\r
        #$#* 77 content: A dusty hall.\r
        #$#* 77 content: Exits lead north.\r
        #$#: 77\r
        #$"#$#not mcp, just quoted\r

        """
        ev = s.receive(Data(edit.utf8))
        let req = ev.compactMap { if case .mcpEdit(let r) = $0 { return r } else { return nil } }.first
        XCTAssertEqual(req?.reference, "#12.desc")
        XCTAssertEqual(req?.name, "Room description")
        XCTAssertEqual(req?.content, "A dusty hall.\nExits lead north.")
        XCTAssertEqual(outputs(ev).map(\.text), ["#$#not mcp, just quoted"])
        // Spoofed message without the key is shown as text.
        ev = s.receive(Data("#$#dns-org-mud-moo-simpleedit-content wrongkey reference: x\r\n".utf8))
        XCTAssertEqual(outputs(ev).count, 1)
        let save = sentText(s.saveEdit(req!, content: "New text"))
        XCTAssertTrue(save[0].hasPrefix("#$#dns-org-mud-moo-simpleedit-set \(key) reference: #12.desc"))
        XCTAssertTrue(save[1].contains("content: New text"))
    }

    func testWorldDecodesOldFilesWithMissingKeys() throws {
        let json = #"{"name":"Old","host":"h","port":23}"#
        let w = try JSONDecoder().decode(World.self, from: Data(json.utf8))
        XCTAssertEqual(w.name, "Old")
        XCTAssertEqual(w.scrollbackLines, 20000)
        let round = try JSONDecoder().decode(World.self, from: JSONEncoder().encode(w))
        XCTAssertEqual(round, w)
    }

    func testCleanHost() {
        XCTAssertEqual(World.cleanHost("\twww.potomacrpg.forum ").host, "www.potomacrpg.forum")
        let a = World.cleanHost("telnet://game.example.com:4201/")
        XCTAssertEqual(a.host, "game.example.com")
        XCTAssertEqual(a.port, 4201)
        XCTAssertEqual(World.cleanHost("https://www.example.com/wiki?x=1").host, "www.example.com")
        XCTAssertEqual(World.cleanHost("::1").host, "::1")
        var w = World(name: " Potomac ", host: " https://x.org:23 ", port: 4201)
        w = w.normalized
        XCTAssertEqual(w.host, "x.org")
        XCTAssertEqual(w.port, 23)
        XCTAssertEqual(w.name, "Potomac")
    }

    func testHTMLLog() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let log = try LogWriter(directory: dir, worldName: "Jeanne@Firan", format: .html, timestamps: false)
        var p = ANSIParser()
        let line = OutputLine(id: 1, line: p.parse("\u{1B}[31m<red>\u{1B}[0m"), timestamp: Date(), kind: .server,
                              spawns: [], showInMain: true, logged: true, highlighted: false, isPrompt: false)
        log.append(line)
        log.close()
        let html = try String(contentsOf: log.url, encoding: .utf8)
        XCTAssertTrue(html.contains("<span style=\"color:#cd3131\">&lt;red&gt;</span>"))
    }

    func testScrollbackSearch() {
        var sb = Scrollback(maxLines: 100)
        for i in 0..<250 {
            sb.append(OutputLine(id: UInt64(i), line: StyledLine(plain: "line \(i)"), timestamp: Date(), kind: .server,
                                 spawns: [], showInMain: true, logged: true, highlighted: false, isPrompt: false))
        }
        XCTAssertLessThanOrEqual(sb.lines.count, 110)
        XCTAssertEqual(sb.search("line 249"), [249])
    }
}

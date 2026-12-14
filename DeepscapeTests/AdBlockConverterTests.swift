//
//  AdBlockConverterTests.swift
//  DeepscapeTests
//
//  Unit tests for the ad-blocking filter pipeline: pattern→regex translation, filter-line
//  parsing, and conversion to WebKit content-blocker entries.
//

import XCTest
import WebKit
@testable import Deepscape

final class AdBlockConverterTests: XCTestCase {

    // MARK: - FilterPatternRegex

    func testDomainAnchorAndSeparator() throws {
        // `||domain.com^` → domain anchor + domain separator for the trailing `^`.
        let regex = try FilterPatternRegex.regex(for: "||example.com^")
        XCTAssertEqual(regex, #"^[^:]+://+([^:/]+\.)?example\.com[/:]"#)
    }

    func testStartAndEndAnchors() throws {
        XCTAssertEqual(try FilterPatternRegex.regex(for: "|http://example.com"),
                       #"^http://example\.com"#)
        XCTAssertEqual(try FilterPatternRegex.regex(for: "example.com|"),
                       #"example\.com$"#)
    }

    func testMidPatternPipeIsEscaped() throws {
        let regex = try FilterPatternRegex.regex(for: "ad|track")
        XCTAssertEqual(regex, #"ad\|track"#)
    }

    func testWildcardAndSeparatorContexts() throws {
        // `*` → `.*`; a `^` after a non-domain context uses the general separator, and at the
        // very end uses the optional end separator.
        XCTAssertEqual(try FilterPatternRegex.regex(for: "/ads/*/banner^"),
                       #"/ads/.*/banner[/:&?]?"#)
        // A `^` mid-pattern (not domain, not last) uses the general separator.
        XCTAssertEqual(try FilterPatternRegex.regex(for: "/ads^js"),
                       #"/ads[/:&?]js"#)
    }

    func testEmptyAndTrivialPatterns() throws {
        for p in ["", "||", "|", "*"] {
            XCTAssertEqual(try FilterPatternRegex.regex(for: p), ".*")
        }
    }

    func testRegexLiteralPassesThrough() throws {
        XCTAssertTrue(FilterPatternRegex.isRegexLiteral("/banner\\d+/"))
        XCTAssertEqual(try FilterPatternRegex.regex(for: "/banner\\d+/"), #"banner\d+"#)
    }

    func testNonASCIIThrows() {
        XCTAssertThrowsError(try FilterPatternRegex.regex(for: "||exämple.com^")) { error in
            XCTAssertEqual(error as? FilterPatternRegex.PatternError, .nonASCII)
        }
    }

    // MARK: - Parser: comments / blanks

    func testCommentsAndBlanks() {
        XCTAssertEqual(FilterRuleParser.parse(""), .empty)
        XCTAssertEqual(FilterRuleParser.parse("   "), .empty)
        XCTAssertEqual(FilterRuleParser.parse("! a comment"), .comment)
        XCTAssertEqual(FilterRuleParser.parse("[Adblock Plus 2.0]"), .comment)
    }

    // MARK: - Parser: network

    func testBasicNetworkBlock() {
        guard case .network(let rule) = FilterRuleParser.parse("||ads.example.com^") else {
            return XCTFail("expected network rule")
        }
        XCTAssertFalse(rule.isException)
        XCTAssertEqual(rule.pattern, "||ads.example.com^")
        XCTAssertNil(rule.resourceTypes)
    }

    func testExceptionRule() {
        guard case .network(let rule) = FilterRuleParser.parse("@@||ads.example.com^") else {
            return XCTFail("expected network rule")
        }
        XCTAssertTrue(rule.isException)
        XCTAssertEqual(rule.pattern, "||ads.example.com^")
    }

    func testResourceTypeAndThirdParty() {
        guard case .network(let rule) = FilterRuleParser.parse("||ads.com^$script,image,third-party") else {
            return XCTFail("expected network rule")
        }
        XCTAssertEqual(rule.resourceTypes, ["script", "image"])
        XCTAssertEqual(rule.loadType, ["third-party"])
    }

    func testResourceTypeMapping() {
        guard case .network(let rule) = FilterRuleParser.parse("||x.com^$xmlhttprequest,stylesheet") else {
            return XCTFail("expected network rule")
        }
        XCTAssertEqual(rule.resourceTypes, ["raw", "style-sheet"])
    }

    func testPingMapsToPingNotRaw() {
        // ABP $ping = hyperlink auditing / sendBeacon only. WebKit `raw` means ALL
        // XHR/fetch, so mapping $ping to raw over-blocks (broke YouTube's videoplayback
        // XHRs via EasyPrivacy's `*$ping,third-party`). It must map to WebKit `ping`.
        guard case .network(let rule) = FilterRuleParser.parse("*$ping,third-party") else {
            return XCTFail("expected network rule")
        }
        XCTAssertEqual(rule.resourceTypes, ["ping"])
        XCTAssertEqual(rule.loadType, ["third-party"])
    }

    func testWebsocketAndOtherMapToOwnTypes() {
        guard case .network(let ws) = FilterRuleParser.parse("||x.com^$websocket") else {
            return XCTFail("expected network rule")
        }
        XCTAssertEqual(ws.resourceTypes, ["websocket"])
        guard case .network(let other) = FilterRuleParser.parse("||x.com^$other") else {
            return XCTFail("expected network rule")
        }
        XCTAssertEqual(other.resourceTypes, ["other"])
        guard case .network(let beacon) = FilterRuleParser.parse("||x.com^$beacon") else {
            return XCTFail("expected network rule")
        }
        XCTAssertEqual(beacon.resourceTypes, ["ping"])
    }

    func testXhrStaysRaw() {
        // XHR/fetch must remain `raw` so a googlevideo.com/videoplayback XHR is governed by
        // raw rules, not swept up by a broad $ping block.
        guard case .network(let rule) = FilterRuleParser.parse("||x.com^$xhr") else {
            return XCTFail("expected network rule")
        }
        XCTAssertEqual(rule.resourceTypes, ["raw"])
    }

    func testNegatedTypesExpandToComplement() {
        guard case .network(let rule) = FilterRuleParser.parse("||x.com^$~script") else {
            return XCTFail("expected network rule")
        }
        XCTAssertEqual(rule.resourceTypes, CBResourceType.all.filter { $0 != "script" })
    }

    func testDomainOption() {
        guard case .network(let rule) = FilterRuleParser.parse("/ads^$domain=example.com|~sub.other.com") else {
            return XCTFail("expected network rule")
        }
        XCTAssertEqual(rule.ifDomains, ["*example.com"])
        XCTAssertEqual(rule.unlessDomains, ["*sub.other.com"])
    }

    func testMatchCaseAndImportant() {
        guard case .network(let rule) = FilterRuleParser.parse("||X.com^$match-case,important") else {
            return XCTFail("expected network rule")
        }
        XCTAssertTrue(rule.matchCase)
        XCTAssertTrue(rule.isImportant)
    }

    func testUnsupportedOption() {
        guard case .unsupported = FilterRuleParser.parse("||x.com^$redirect=noop.js") else {
            return XCTFail("expected unsupported")
        }
        guard case .unsupported = FilterRuleParser.parse("||x.com^$object") else {
            return XCTFail("expected unsupported for object-only rule")
        }
    }

    func testXhrRemoveparamBecomesRequestRewrite() throws {
        let line = "/GetPlaybackResources?$xhr,removeparam=deviceAdInsertionTypeOverride,domain=www.primevideo.com"
        guard case .injected(let rule) = FilterRuleParser.parse(line) else {
            return XCTFail("expected a tier-2 request rewrite")
        }
        XCTAssertEqual(rule.kind, .requestRewrite)
        XCTAssertEqual(rule.body, line)
        XCTAssertEqual(rule.includeDomains, ["*www.primevideo.com"])
        XCTAssertTrue(rule.requiresInjectedEngine)
        XCTAssertTrue(rule.runsInPageWorld)
        let rewrite = try XCTUnwrap(rule.rewrite)
        XCTAssertEqual(rewrite.operation, .removeparam)
        XCTAssertEqual(rewrite.value, "deviceAdInsertionTypeOverride")
        XCTAssertEqual(rewrite.urlRegex, try FilterPatternRegex.regex(for: "/GetPlaybackResources?"))
        XCTAssertFalse(rewrite.isException)
    }

    func testUritransformRegexRuleAndSpellings() throws {
        let line = #"/(.*\/GetPlaybackResources\?.*)%2CCuepointPlaylist(.*)/$xhr,uritransform=//$1$2/"#
        guard case .injected(let rule) = FilterRuleParser.parse(line) else {
            return XCTFail("expected a tier-2 request rewrite")
        }
        let rewrite = try XCTUnwrap(rule.rewrite)
        XCTAssertEqual(rewrite.operation, .uritransform)
        XCTAssertEqual(rewrite.value, "//$1$2/")
        XCTAssertEqual(rewrite.urlRegex, #"(.*\/GetPlaybackResources\?.*)%2CCuepointPlaylist(.*)"#)

        guard case .injected(let legacy) = FilterRuleParser.parse("||a.com^$xhr,urltransform=/x/y/") else {
            return XCTFail("urltransform should parse as uritransform")
        }
        XCTAssertEqual(legacy.rewrite?.operation, .uritransform)
    }

    func testRewriteExceptionsAndOptions() throws {
        guard case .injected(let exception) = FilterRuleParser.parse("@@||che168.com^$xhr,removeparam=s_cid") else {
            return XCTFail("expected a tier-2 request rewrite")
        }
        XCTAssertEqual(exception.rewrite?.isException, true)

        guard case .injected(let bare) = FilterRuleParser.parse("||go.example.com^$xhr,3p,important,removeparam") else {
            return XCTFail("expected a tier-2 request rewrite")
        }
        let rewrite = try XCTUnwrap(bare.rewrite)
        XCTAssertEqual(rewrite.value, "")
        XCTAssertEqual(rewrite.loadType, "third-party")
        XCTAssertTrue(rewrite.isImportant)
    }

    func testRewriteOutsideXhrIsUnsupported() {
        // The page-world engine only reaches XHR / fetch(), so document and untyped rewrites
        // stay unsupported rather than half-applied.
        for line in ["||amazon.com/s/ref=$doc,uritransform=/\\/ref=[^\\/?#]+//",
                     "||example.com^$removeparam=utm_source",
                     "||example.com^$script,removeparam=x"] {
            guard case .unsupported = FilterRuleParser.parse(line) else {
                return XCTFail("expected unsupported: \(line)")
            }
        }
    }

    // MARK: - Domains WebKit can't take as written

    func testPunycodeMatchesIDNA() {
        // Reference values from Python's `str.encode("idna")`.
        XCTAssertEqual(Punycode.encodeDomain("fanserial.сс"), "fanserial.xn--q1aa")
        XCTAssertEqual(Punycode.encodeDomain("bücher.de"), "xn--bcher-kva.de")
        XCTAssertEqual(Punycode.encodeDomain("München.de"), "xn--mnchen-3ya.de")
        XCTAssertEqual(Punycode.encodeDomain("пример.рф"), "xn--e1afmkfd.xn--p1ai")
        XCTAssertEqual(Punycode.encodeDomain("例え.jp"), "xn--r8jz45g.jp")
        XCTAssertEqual(Punycode.encodeDomain("ÄÖÜ.de"), "xn--4ca0bs.de")
        XCTAssertEqual(Punycode.encodeDomain("plain.com"), "plain.com")
    }

    func testNonASCIIDomainsArePunycoded() {
        guard case .network(let net) = FilterRuleParser.parse("/player/fan.xml$domain=1fanserials.ru|fanserial.сс") else {
            return XCTFail("expected a network rule")
        }
        XCTAssertEqual(net.ifDomains, ["*1fanserials.ru", "*fanserial.xn--q1aa"])
        guard case .injected(let hide) = FilterRuleParser.parse("fanserial.сс,~www.fanserial.сс##.promo") else {
            return XCTFail("expected a hide rule")
        }
        XCTAssertEqual(hide.includeDomains, ["*fanserial.xn--q1aa"])
        XCTAssertEqual(hide.excludeDomains, ["*www.fanserial.xn--q1aa"])
    }

    func testRegexDomainHideGoesToInjectedEngine() {
        let line = #"/^www\.selcuksportshd[a-z0-9-]+\.xyz$/,example.com##.banners"#
        guard case .injected(let rule) = FilterRuleParser.parse(line) else { return XCTFail("expected a hide rule") }
        XCTAssertEqual(rule.kind, .hide)
        XCTAssertEqual(rule.includeDomains, [#"/^www\.selcuksportshd[a-z0-9-]+\.xyz$/"#, "*example.com"])
        XCTAssertTrue(rule.requiresInjectedEngine, "a trigger can't express a regex domain")
    }

    func testRegexDomainNetworkRules() {
        // Only a regex inclusion: dropping it would block everywhere.
        guard case .unsupported = FilterRuleParser.parse(#"||cdn.example.com/img/$domain=/^main\.player[a-z0-9-]+\.click$/"#) else {
            return XCTFail("expected unsupported")
        }
        // A regex exclusion: dropping it would block on the sites it exempts.
        guard case .unsupported = FilterRuleParser.parse(#"||ads.example.com^$domain=~/^x[0-9]+\.com$/"#) else {
            return XCTFail("expected unsupported")
        }
        // Plain inclusions alongside a regex one: the regex goes, the rule stays scoped.
        guard case .network(let net) = FilterRuleParser.parse(#"||ads.example.com^$domain=a.com|/^(b|c)\.com$/|d.com"#) else {
            return XCTFail("expected a network rule")
        }
        XCTAssertEqual(net.ifDomains, ["*a.com", "*d.com"])
    }

    func testSplitOutsideRegexKeepsRegexWhole() {
        XCTAssertEqual(FilterRuleParser.splitOutsideRegex(#"a.com|/^(b|c)\.com$/|d.com"#, separator: "|").map(String.init),
                       ["a.com", #"/^(b|c)\.com$/"#, "d.com"])
        XCTAssertEqual(FilterRuleParser.splitOutsideRegex(#"xhr,domain=/^x[a-z]{2,5}\.com$/,3p"#, separator: ",").map(String.init),
                       ["xhr", #"domain=/^x[a-z]{2,5}\.com$/"#, "3p"])
        XCTAssertEqual(FilterRuleParser.splitOutsideRegex("xhr,uritransform=//$1$2/,domain=a.com", separator: ",").map(String.init),
                       ["xhr", "uritransform=//$1$2/", "domain=a.com"])
    }

    func testParallelParseMatchesSequential() {
        let lines = (0..<5000).map { i -> String in
            switch i % 5 {
            case 0: return "||ads\(i).example.com^$third-party"
            case 1: return "example\(i).com##.ad-\(i)"
            case 2: return "! comment \(i)"
            case 3: return "site\(i).com##+js(set, x\(i), true)"
            default: return ""
            }
        }
        let text = lines.joined(separator: "\n")
        XCTAssertEqual(FilterRuleParser.parseLines(text), lines.map(FilterRuleParser.parse))
    }

    // MARK: - Block list planning

    func testAnchoredHost() {
        XCTAssertEqual(FilterPatternRegex.anchoredHost("||ads.Example.com^"), "ads.example.com")
        XCTAssertEqual(FilterPatternRegex.anchoredHost("||example.com/banner/"), "example.com")
        XCTAssertEqual(FilterPatternRegex.anchoredHost("||example.com:8080/x"), "example.com")
        XCTAssertEqual(FilterPatternRegex.anchoredHost("||example.com|"), "example.com")
        // Without a separator the pattern also matches `example.community`.
        XCTAssertNil(FilterPatternRegex.anchoredHost("||example.com"))
        XCTAssertNil(FilterPatternRegex.anchoredHost("||example.com*"))
        XCTAssertNil(FilterPatternRegex.anchoredHost("||ads.*.com^"))
        XCTAssertNil(FilterPatternRegex.anchoredHost("|https://example.com/"))
        XCTAssertNil(FilterPatternRegex.anchoredHost("/ads/banner"))
    }

    func testPlannerGivesEachListOnlyTheExceptionsThatCanCancelItsBlocks() {
        let result = ContentBlockerConverter.convert(text: """
            ||a.example.com^
            ||other.org^
            /generic-ad/
            @@||example.com^$script
            @@||x.a.example.com^
            @@||unrelated.net^
            @@/allowed/*$image
            ||important.com^$important
            """)
        // Room for one anchored block per list.
        let lists = BlockListPlanner.plan(result, maxEntries: 3, maxUnanchoredBlocks: 10)
        func filters(_ entries: [CBEntry]) -> [String] { entries.map(\.trigger.urlFilter) }
        let unanchoredException = filters(result.exceptionEntries).first { $0.contains("allowed") }!
        let superdomain = filters(result.exceptionEntries).first { $0.contains("example\\.com") && !$0.contains("x\\.a") }!
        let subdomain = filters(result.exceptionEntries).first { $0.contains("x\\.a") }!

        let aList = lists.first { filters($0.blocks).contains { $0.contains("a\\.example") } }!
        XCTAssertEqual(Set(filters(aList.exceptions)), [unanchoredException, superdomain, subdomain])
        let otherList = lists.first { filters($0.blocks).contains { $0.contains("other\\.org") } }!
        XCTAssertEqual(filters(otherList.exceptions), [unanchoredException])
        // An unanchored block can match any host, so its list carries every exception.
        let genericList = lists.first { filters($0.blocks).contains { $0.contains("generic-ad") } }!
        XCTAssertEqual(genericList.exceptions.count, result.exceptionEntries.count)
        // `$important` blocks sit apart, where no exception can cancel them.
        let importantList = lists.first { filters($0.blocks).contains { $0.contains("important") } }!
        XCTAssertTrue(importantList.exceptions.isEmpty)
        XCTAssertEqual(importantList.blocks.count, 1)
        // Every block is in exactly one list.
        XCTAssertEqual(lists.reduce(0) { $0 + $1.blocks.count }, result.blockEntries.count + result.importantEntries.count)
    }

    func testRegexRuleWithOptions() {
        guard case .network(let rule) = FilterRuleParser.parse("/banners?/$image") else {
            return XCTFail("expected network rule")
        }
        XCTAssertEqual(rule.pattern, "/banners?/")
        XCTAssertEqual(rule.resourceTypes, ["image"])
    }

    // MARK: - Parser: cosmetic

    func testGenericHide() {
        guard case .injected(let rule) = FilterRuleParser.parse("##.ad-banner") else {
            return XCTFail("expected cosmetic rule")
        }
        XCTAssertEqual(rule.kind, .hide)
        XCTAssertEqual(rule.body, ".ad-banner")
        XCTAssertTrue(rule.includeDomains.isEmpty)
    }

    func testDomainScopedHide() {
        guard case .injected(let rule) = FilterRuleParser.parse("example.com,~sub.example.com##.ad") else {
            return XCTFail("expected cosmetic rule")
        }
        XCTAssertEqual(rule.kind, .hide)
        XCTAssertEqual(rule.includeDomains, ["*example.com"])
        XCTAssertEqual(rule.excludeDomains, ["*sub.example.com"])
    }

    func testProceduralCosmeticClassified() {
        guard case .injected(let rule) = FilterRuleParser.parse("example.com##.ad:has-text(Sponsored)") else {
            return XCTFail("expected cosmetic rule")
        }
        XCTAssertEqual(rule.kind, .procedural)
    }

    func testScriptletClassified() {
        guard case .injected(let rule) = FilterRuleParser.parse("example.com##+js(set-constant, adblock, true)") else {
            return XCTFail("expected cosmetic rule")
        }
        XCTAssertEqual(rule.kind, .scriptlet)
    }

    func testExceptionCosmeticClassified() {
        guard case .injected(let rule) = FilterRuleParser.parse("example.com#@#.ad") else {
            return XCTFail("expected cosmetic rule")
        }
        XCTAssertEqual(rule.kind, .exception)
    }

    func testScriptletExceptionClassified() {
        // Both forms go to the page world with the scriptlets they cancel, where the runner
        // drops the named scriptlet (or, for `+js()`, every one) on the rule's domains.
        for line in ["example.com#@#+js(set-constant, adblock, true)", "example.com#@#+js()"] {
            guard case .injected(let rule) = FilterRuleParser.parse(line) else {
                return XCTFail("expected cosmetic rule for \(line)")
            }
            XCTAssertEqual(rule.kind, .scriptletException, line)
            XCTAssertTrue(rule.runsInPageWorld, line)
        }
    }

    // MARK: - SafariRegex (WebKit-compatible url-filter validation)

    func testSafariRegexPassesSupportedConstructs() {
        XCTAssertEqual(SafariRegex.makeCompatible(#"example\.com"#), #"example\.com"#)
        XCTAssertEqual(SafariRegex.makeCompatible("ab*c?"), "ab*c?")
        XCTAssertEqual(SafariRegex.makeCompatible("(?:ab)+c"), "(?:ab)+c")
        XCTAssertEqual(SafariRegex.makeCompatible("[a-z|]"), "[a-z|]") // pipe literal inside class
        // Patterns generated by FilterPatternRegex must always pass unchanged.
        let generated = try! FilterPatternRegex.regex(for: "||example.com^")
        XCTAssertEqual(SafariRegex.makeCompatible(generated), generated)
    }

    func testSafariRegexDropsUnsupportedConstructs() {
        XCTAssertNil(SafariRegex.makeCompatible("a|b"))        // alternation
        XCTAssertNil(SafariRegex.makeCompatible("a{3}"))       // bounded quantifier
        XCTAssertNil(SafariRegex.makeCompatible("a{2,}"))
        XCTAssertNil(SafariRegex.makeCompatible("a(?=b)"))     // lookahead
        XCTAssertNil(SafariRegex.makeCompatible("(?<=a)b"))    // lookbehind
        XCTAssertNil(SafariRegex.makeCompatible(#"\bword"#))   // word boundary
    }

    func testSafariRegexSubstitutesShorthandClasses() {
        XCTAssertEqual(SafariRegex.makeCompatible(#"\d+"#), "[0-9]+")
        XCTAssertEqual(SafariRegex.makeCompatible(#"[\d.]"#), "[0-9.]")
        XCTAssertEqual(SafariRegex.makeCompatible(#"\w"#), "[A-Za-z0-9_]")
        XCTAssertEqual(SafariRegex.makeCompatible(#"\D"#), "[^0-9]")
    }

    func testConverterDropsUncompilableRegexLiterals() {
        // A `/regex/` literal using an unsupported construct is dropped (counted as an error)
        // rather than poisoning the whole list.
        let result = ContentBlockerConverter.convert(text: #"/(https?:\/\/)\w{30,}\.me\//"#)
        XCTAssertTrue(result.entries.isEmpty)
        XCTAssertEqual(result.stats.errors, 1)
    }

    // MARK: - Converter

    func testNetworkBlockConversion() {
        let result = ContentBlockerConverter.convert(text: "||ads.example.com^$script")
        XCTAssertEqual(result.entries.count, 1)
        let entry = result.entries[0]
        XCTAssertEqual(entry.action.type, .block)
        XCTAssertEqual(entry.trigger.resourceType, ["script"])
        XCTAssertEqual(result.stats.networkBlock, 1)
    }

    func testHideRulesAreCombinedPerScope() {
        // Two generic hides collapse into a single css-display-none entry with a joined
        // selector; a domain-scoped hide becomes its own entry.
        let text = """
        ##.ad-one
        ##.ad-two
        example.com##.ad-three
        """
        let result = ContentBlockerConverter.convert(text: text)
        let hides = result.entries.filter { $0.action.type == .cssDisplayNone }
        XCTAssertEqual(hides.count, 2)
        let generic = hides.first { $0.trigger.ifDomain == nil }
        XCTAssertEqual(generic?.action.selector, ".ad-one, .ad-two")
        let scoped = hides.first { $0.trigger.ifDomain == ["*example.com"] }
        XCTAssertEqual(scoped?.action.selector, ".ad-three")
        XCTAssertEqual(result.stats.cosmeticTier1, 3)
    }

    func testProceduralAndScriptletGoToTier2() {
        let text = """
        example.com##.ad:has-text(Ad)
        example.com##+js(set-constant, x, true)
        """
        let result = ContentBlockerConverter.convert(text: text)
        XCTAssertTrue(result.entries.isEmpty)
        XCTAssertEqual(result.tier2Rules.count, 2)
        XCTAssertEqual(result.stats.tier2, 2)
    }

    func testEntryOrderingBlockHideExceptionImportant() {
        let text = """
        ||block.com^
        ##.ad
        @@||allow.com^
        ||important.com^$important
        """
        let result = ContentBlockerConverter.convert(text: text)
        let types = result.entries.map { $0.action.type }
        XCTAssertEqual(types, [.block, .cssDisplayNone, .ignorePreviousRules, .block])
        // The trailing block is the $important one, placed after the exception so it wins.
        XCTAssertEqual(result.entries.last?.trigger.urlFilter,
                       try? FilterPatternRegex.regex(for: "||important.com^"))
    }

    func testIfDomainAndUnlessDomainNotBothOnNetworkTrigger() {
        // WebKit forbids both on one trigger; includes win.
        let result = ContentBlockerConverter.convert(text: "/ads^$domain=a.com|~b.com")
        let trigger = result.entries.first?.trigger
        XCTAssertEqual(trigger?.ifDomain, ["*a.com"])
        XCTAssertNil(trigger?.unlessDomain)
    }

    func testEndToEndProducesValidJSON() throws {
        let text = """
        ! Title: Test list
        ||ads.example.com^$third-party
        @@||ads.example.com/allowed^
        ##.banner-ad
        example.com##.sponsored
        example.com##.tracker:has-text(Promoted)
        """
        let result = ContentBlockerConverter.convert(text: text)
        let json = try ContentBlockerConverter.json(for: result.entries)

        // Re-decode to confirm the JSON is well-formed and round-trips.
        let decoded = try JSONDecoder().decode([CBEntry].self, from: Data(json.utf8))
        XCTAssertEqual(decoded, result.entries)

        XCTAssertEqual(result.stats.networkBlock, 1)
        XCTAssertEqual(result.stats.networkException, 1)
        XCTAssertEqual(result.stats.cosmeticTier1, 2)
        XCTAssertEqual(result.stats.tier2, 1)
    }

    // MARK: - Tier-2 injected engine (Phases B & C)

    func testRequiresInjectedEngineClassification() {
        // Plain generic / single-scope hides stay tier 1.
        XCTAssertFalse(InjectedRule(kind: .hide, body: ".ad").requiresInjectedEngine)
        XCTAssertFalse(InjectedRule(kind: .hide, body: ".ad", includeDomains: ["*a.com"]).requiresInjectedEngine)
        XCTAssertFalse(InjectedRule(kind: .hide, body: ".ad", excludeDomains: ["*a.com"]).requiresInjectedEngine)
        // A hide needing both an include and an exclude scope can't be a single WebKit trigger.
        XCTAssertTrue(InjectedRule(kind: .hide, body: ".ad",
                                   includeDomains: ["*a.com"], excludeDomains: ["*b.a.com"]).requiresInjectedEngine)
        // Everything non-hide is always tier 2.
        for kind in [InjectedRule.Kind.procedural, .scriptlet, .style, .exception, .requestRewrite] {
            XCTAssertTrue(InjectedRule(kind: kind, body: "x").requiresInjectedEngine, "\(kind) should be tier 2")
        }
    }

    func testTier2CosmeticsExtractionMatchesConverter() {
        // The cheap tier-2-only parse must agree with what a full convert routes to tier 2.
        let text = """
        ||ads.example.com^$script
        ##.banner-ad
        example.com##.sponsored
        example.com##.tracker:has-text(Promoted)
        example.com##+js(set-constant, x, true)
        example.com,~sub.example.com##.dual-scope
        #@#.sponsored
        """
        let full = ContentBlockerConverter.convert(text: text).tier2Rules
        let cheap = ContentBlockerConverter.tier2Rules(text: text)
        XCTAssertEqual(cheap, full)
        // procedural + scriptlet + dual-scope hide + exception + the `.sponsored` hide
        // promoted to tier 2 by the matching `#@#.sponsored` exception = 5.
        XCTAssertEqual(cheap.count, 5)
    }

    func testExceptionPromotesMatchingHideToTier2() {
        // Bug A: a plain hide that a `#@#` un-hide must be able to cancel can't stay in tier 1
        // (WebKit force-applies css-display-none; a tier-2 exception can't undo it). It's
        // promoted to tier 2, where adblock-cosmetic.js resolves the un-hide per host.
        let text = """
        e.mail.ru###app-canvas .advert-column
        e.mail.ru#@##app-canvas .advert-column
        e.mail.ru##.unrelated-ad
        """
        let result = ContentBlockerConverter.convert(text: text)
        // The un-hidable hide is gone from tier 1; the unrelated hide stays.
        let hides = result.entries.filter { $0.action.type == .cssDisplayNone }
        XCTAssertEqual(hides.count, 1)
        XCTAssertEqual(hides.first?.action.selector, ".unrelated-ad")
        // Tier 2 carries the promoted hide plus the exception itself.
        let tier2Hide = result.tier2Rules.first { $0.kind == .hide }
        XCTAssertEqual(tier2Hide?.body, "#app-canvas .advert-column")
        XCTAssertTrue(result.tier2Rules.contains { $0.kind == .exception })
        // Both conversion paths agree on the promotion.
        XCTAssertEqual(ContentBlockerConverter.tier2Rules(text: text), result.tier2Rules)
    }

    func testCosmeticRuleCodableRoundTrip() throws {
        // The tier-2 disk cache and the injected-JS payload both rely on this encoding, with
        // the Kind raw values the JS engine switches on.
        let rules = [
            InjectedRule(kind: .scriptlet, body: "+js(set-constant, x, true)", includeDomains: ["*a.com"]),
            InjectedRule(kind: .procedural, body: ".ad:upward(2)", excludeDomains: ["*b.com"]),
        ]
        let data = try JSONEncoder().encode(rules)
        XCTAssertEqual(try JSONDecoder().decode([InjectedRule].self, from: data), rules)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"scriptlet\""))
    }

    func testBuildUserScriptsSplitsByWorld() throws {
        // Scriptlets go to the page-world script; everything else to the cosmetic script.
        // Each embeds only its own slice — no rule data crosses the world boundary.
        let rules = [
            InjectedRule(kind: .scriptlet, body: "+js(set-constant, adConfig, false)"),
            InjectedRule(kind: .procedural, body: ".ad:has-text(Sponsored)"),
        ]
        let (cosmetic, scriptlet) = AdBlockUserScripts.build(from: rules)
        let cosmeticSource = try XCTUnwrap(cosmetic?.source)
        let scriptletSource = try XCTUnwrap(scriptlet?.source)

        XCTAssertTrue(scriptletSource.contains("set-constant, adConfig, false"))
        XCTAssertFalse(scriptletSource.contains("has-text(Sponsored)"))
        XCTAssertTrue(cosmeticSource.contains("has-text(Sponsored)"))
        XCTAssertFalse(cosmeticSource.contains("adConfig"))

        // WKUserScript's content world isn't publicly readable, but injectionTime is.
        XCTAssertEqual(cosmetic?.injectionTime, .atDocumentStart)
        XCTAssertEqual(scriptlet?.injectionTime, .atDocumentStart)
    }

    func testBuildUserScriptsPutsRequestRewritesInPageWorld() throws {
        // Request rewrites wrap the page's own XHR / fetch(), so they ride in the page-world
        // script alongside the scriptlets and never reach the cosmetic world.
        guard case .injected(let rewrite) = FilterRuleParser.parse("||a.com/api^$xhr,removeparam=ad_id") else {
            return XCTFail("expected a tier-2 request rewrite")
        }
        let (cosmetic, scriptlet) = AdBlockUserScripts.build(from: [rewrite])
        XCTAssertNil(cosmetic)
        let source = try XCTUnwrap(scriptlet?.source)
        XCTAssertTrue(source.contains("\"request-rewrite\""))
        XCTAssertTrue(source.contains("ad_id"))
        XCTAssertTrue(source.contains("dsRewriteRequestUrl"))
    }

    func testPageScriptRegistersEveryScriptletBeforeRunning() throws {
        // The runner must come after every file that adds to DS_SCRIPTLETS, or a rule naming a
        // later-registered scriptlet would be skipped as unknown.
        let (_, scriptlet) = AdBlockUserScripts.build(from: [InjectedRule(kind: .scriptlet, body: "+js(nowebrtc)")])
        let source = try XCTUnwrap(scriptlet?.source)
        let registration = try XCTUnwrap(source.range(of: "DS_SCRIPTLETS[\"ds-hls-skip-ads\"] ="))
        let runner = try XCTUnwrap(source.range(of: "var applicableRules = dsApplicableRules"))
        XCTAssertLessThan(registration.lowerBound, runner.lowerBound)
    }

    func testBuildUserScriptsOmitsAbsentKinds() {
        // No scriptlets → no page-world script (and vice versa).
        let cosmeticOnly = AdBlockUserScripts.build(from: [InjectedRule(kind: .hide, body: ".a", includeDomains: ["*x.com"], excludeDomains: ["*y.x.com"])])
        XCTAssertNotNil(cosmeticOnly.cosmetic)
        XCTAssertNil(cosmeticOnly.scriptlet)

        let scriptletOnly = AdBlockUserScripts.build(from: [InjectedRule(kind: .scriptlet, body: "+js(nowebrtc)")])
        XCTAssertNil(scriptletOnly.cosmetic)
        XCTAssertNotNil(scriptletOnly.scriptlet)

        XCTAssertEqual(AdBlockUserScripts.build(from: []).cosmetic, nil)
        XCTAssertEqual(AdBlockUserScripts.build(from: []).scriptlet, nil)
    }
}

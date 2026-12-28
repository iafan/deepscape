//
//  SplitLayoutTests.swift
//  DeepscapeTests
//
//  Verifies how a split sizes its panes as they are added, removed, swapped and evened out,
//  and which tab keeps a user-chosen name as a surface moves into and out of a sub-pane.
//

import XCTest
@testable import Deepscape

final class SplitLayoutTests: XCTestCase {

    private func pane() -> PaneNode { .group(TabGroup(tabs: [Tab.newTab()])) }

    private func assertRatios(_ split: SplitNode, _ expected: [Double],
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(split.ratios.count, expected.count, file: file, line: line)
        for (actual, expected) in zip(split.ratios, expected) {
            XCTAssertEqual(actual, expected, accuracy: 0.0001, file: file, line: line)
        }
    }

    // MARK: - Sizes

    func testAddedPaneTakesEqualShareAndRemovingItRestoresSizes() {
        let split = SplitNode(orientation: .horizontal, children: [pane(), pane()], ratios: [0.75, 0.25])
        let preview = split.ratios(insertingAt: 1)
        split.insertChild(pane(), at: 1)
        assertRatios(split, [0.5, 1.0 / 3, 1.0 / 6])
        XCTAssertEqual(split.ratios, preview)

        split.removeChild(at: 1)
        assertRatios(split, [0.75, 0.25])
    }

    func testSwappedPanesKeepTheirSizes() {
        let children = [pane(), pane(), pane()]
        let split = SplitNode(orientation: .horizontal, children: children, ratios: [0.5, 0.3, 0.2])
        split.swapChildren(at: 1)
        XCTAssertEqual(split.children.map(\.id), [children[0].id, children[2].id, children[1].id])
        assertRatios(split, [0.5, 0.2, 0.3])

        split.swapChildren(at: 2)   // no pane after the last one
        assertRatios(split, [0.5, 0.2, 0.3])
    }

    func testIsEven() {
        let split = SplitNode(orientation: .vertical, children: [pane(), pane()], ratios: [0.7, 0.3])
        XCTAssertFalse(split.isEven)
        split.ratios = SplitNode.normalize(nil, count: 2)
        XCTAssertTrue(split.isEven)
    }

    // MARK: - Names

    func testRenamedTabKeepsItsNameThroughASplit() {
        var outer = Tab(title: "My project", autoTitle: false, surface: Surface(content: .new))
        let leaf = Tab(carryingSurfaceOf: outer)
        XCTAssertTrue(leaf.autoTitle)
        XCTAssertEqual(leaf.displayTitle, "New Tab")

        outer.becomeContainer(of: .group(TabGroup(tabs: [leaf])))
        XCTAssertEqual(outer.title, "My project")

        outer.adoptSurface(of: Tab(title: "Shell", autoTitle: false, surface: Surface(content: .new)))
        XCTAssertEqual(outer.title, "My project")
        XCTAssertFalse(outer.autoTitle)
    }

    func testUnwrappingKeepsTheOuterNameElseTheInner() {
        let inner = Tab(title: "Shell", autoTitle: false, surface: Surface(content: .new), styleOverride: "dark")
        let wrapped = PaneNode.group(TabGroup(tabs: [inner]))

        var named = Tab(title: "My project", autoTitle: false, styleOverride: "light", pane: wrapped)
        named.absorb(inner)
        XCTAssertEqual(named.title, "My project")
        XCTAssertEqual(named.styleOverride, "light")
        XCTAssertNotNil(named.surface)

        var unnamed = Tab(title: PaneBuilder.defaultContainerTitle, pane: wrapped)
        unnamed.absorb(inner)
        XCTAssertEqual(unnamed.title, "Shell")
        XCTAssertFalse(unnamed.autoTitle)
        XCTAssertEqual(unnamed.styleOverride, "dark")
    }

    func testAutomaticLabelMovesWithTheSurface() {
        var outer = Tab(title: "Example", surface: Surface(content: .new))
        let leaf = Tab(carryingSurfaceOf: outer)
        XCTAssertEqual(leaf.title, "Example")

        outer.becomeContainer(of: .group(TabGroup(tabs: [leaf])))
        XCTAssertEqual(outer.title, PaneBuilder.defaultContainerTitle)

        outer.adoptSurface(of: leaf)
        XCTAssertEqual(outer.title, "Example")
        XCTAssertTrue(outer.autoTitle)
    }
}

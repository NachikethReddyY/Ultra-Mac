import Foundation
import SwiftUI
import Testing
@testable import UltraMacCore

@MainActor
struct IslandHomeTests {
    private func widget(_ id: String, order: Int, byDefault: Bool = true) -> IslandWidget {
        IslandWidget(id: id, title: id, symbol: "circle", order: order, shownByDefault: byDefault) { EmptyView() }
    }

    @Test func testBeforeChoosingHomeShowsTheDefaultWidgets() {
        let widgets = [widget("a", order: 0), widget("b", order: 1, byDefault: false)]
        #expect(HomeLayout(chosen: nil).visible(widgets).map(\.id) == ["a"])
    }

    @Test func testToggleAddsAndRemoves() {
        let widgets = [widget("a", order: 0), widget("b", order: 1, byDefault: false)]
        var layout = HomeLayout(chosen: nil)
        layout.toggle(widgets[1], among: widgets)
        #expect(layout.visible(widgets).map(\.id) == ["a", "b"])
        layout.toggle(widgets[0], among: widgets)
        #expect(layout.visible(widgets).map(\.id) == ["b"])
    }

    @Test func testChoicesForAbsentWidgetsAreKept() {
        let widgets = [widget("a", order: 0)]
        var layout = HomeLayout(chosen: ["a", "later"])
        layout.toggle(widgets[0], among: widgets)
        #expect(layout.chosen == ["later"])
    }

    @Test func testWidgetsAreOrdered() {
        let center = IslandCenter()
        center.register(widget: widget("late", order: 5))
        center.register(widget: widget("early", order: 1))
        #expect(center.widgets.map(\.id) == ["early", "late"])
        center.unregister(widget: "early")
        #expect(center.widgets.map(\.id) == ["late"])
    }
}

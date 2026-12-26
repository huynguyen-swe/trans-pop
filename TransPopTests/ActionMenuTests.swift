import Foundation
import AppKit
import Testing
@testable import TransPop

struct ActionMenuModelTests {
    private let returnKey: UInt16 = 36, upKey: UInt16 = 126, downKey: UInt16 = 125, letterKey: UInt16 = 0

    @Test func withASelectionEverythingIsEnabledAndTheFirstItemHighlighted() {
        let model = ActionMenuModel(hasSelection: true, translateTitle: "Translate to Vietnamese")
        #expect(model.items.map { $0.action } == [.translateSelection, .translateTo, .fixGrammar, .polish, .translateArea, .selectArea])
        #expect(model.items.allSatisfy { $0.isEnabled })
        #expect(model.items[0].title == "Translate to Vietnamese")
        #expect(model.highlightedAction == .translateSelection)
        #expect(model.hint == nil)
        #expect(model.areaStart == 4)
    }

    @Test func withoutASelectionOnlyScreenAreaItemsWork() {
        let model = ActionMenuModel(hasSelection: false, translateTitle: "Translate to Vietnamese")
        #expect(model.hint == "No text selected")
        #expect(model.items.filter { $0.isEnabled }.map { $0.action } == [.translateArea, .selectArea])
        #expect(model.highlightedAction == .translateArea)
        #expect(model.command(keyCode: letterKey, characters: "g", shift: false) == .ignore)
        #expect(model.command(keyCode: letterKey, characters: "G", shift: true) == .ignore)
        #expect(model.command(keyCode: letterKey, characters: "S", shift: true) == .run(.selectArea))
    }

    @Test func keysMatchTheHotkeysWithShiftForScreenAreas() {
        let model = ActionMenuModel(hasSelection: true, translateTitle: "x")
        #expect(model.command(keyCode: letterKey, characters: "d", shift: false) == .run(.translateSelection))
        #expect(model.command(keyCode: letterKey, characters: "D", shift: true) == .run(.translateArea))
        #expect(model.command(keyCode: letterKey, characters: "g", shift: false) == .run(.fixGrammar))
        #expect(model.command(keyCode: letterKey, characters: "p", shift: false) == .run(.polish))
        #expect(model.command(keyCode: letterKey, characters: "l", shift: false) == .run(.translateTo))
        #expect(model.command(keyCode: letterKey, characters: "x", shift: false) == .ignore)
        #expect(model.command(keyCode: returnKey, characters: "\r", shift: false) == .runHighlighted)
        #expect(model.command(keyCode: upKey, characters: nil, shift: false) == .moveUp)
        #expect(model.command(keyCode: downKey, characters: nil, shift: false) == .moveDown)
    }

    @Test func arrowsSkipDimmedItemsAndStopAtTheEnds() {
        var model = ActionMenuModel(hasSelection: false, translateTitle: "x")
        model.moveHighlight(by: -1)
        #expect(model.highlightedAction == .translateArea)
        model.moveHighlight(by: 1)
        #expect(model.highlightedAction == .selectArea)
        model.moveHighlight(by: 1)
        #expect(model.highlightedAction == .selectArea)

        var full = ActionMenuModel(hasSelection: true, translateTitle: "x")
        full.moveHighlight(by: 1)
        #expect(full.highlightedAction == .translateTo)
        full.highlight(0)
        #expect(full.highlightedAction == .translateSelection)
        full.highlight(.polish)
        #expect(full.highlightedAction == .polish)
    }

    @Test func keyLabels() {
        #expect(AppAction.translateSelection.menuKeyLabel == "D")
        #expect(AppAction.selectArea.menuKeyLabel == "⇧S")
        #expect(AppAction.copyText.menuKeyLabel == "C")
    }

    @Test func theActionMenuHasNoCopy() {
        let model = ActionMenuModel(hasSelection: true, translateTitle: "x")
        #expect(model.command(keyCode: letterKey, characters: "c", shift: false) == .ignore)
    }
}

struct ReadTextActionsTests {
    private let letterKey: UInt16 = 0, returnKey: UInt16 = 36

    private var model: ActionMenuModel {
        ActionMenuModel(actions: AppAction.readTextActions, translateTitle: "Translate to Vietnamese")
    }

    @Test func copyComesFirstThenTheTextActionsWithoutASeparator() {
        #expect(model.items.map { $0.action } == [.copyText, .translateSelection, .translateTo, .fixGrammar, .polish])
        #expect(model.items.map { $0.title } == ["Copy", "Translate to Vietnamese", "Translate to…", "Fix grammar", "Polish"])
        #expect(model.items.allSatisfy { $0.isEnabled })
        #expect(model.hint == nil)
        #expect(model.highlightedAction == .copyText)
        #expect(model.areaStart == model.items.count)
    }

    @Test func keysAreTheActionMenuKeysPlusCopy() {
        #expect(model.command(keyCode: letterKey, characters: "c", shift: false) == .run(.copyText))
        #expect(model.command(keyCode: letterKey, characters: "d", shift: false) == .run(.translateSelection))
        #expect(model.command(keyCode: letterKey, characters: "l", shift: false) == .run(.translateTo))
        #expect(model.command(keyCode: letterKey, characters: "g", shift: false) == .run(.fixGrammar))
        #expect(model.command(keyCode: letterKey, characters: "p", shift: false) == .run(.polish))
        #expect(model.command(keyCode: returnKey, characters: "\r", shift: false) == .runHighlighted)
        // No screen area items here: Shift letters do nothing.
        #expect(model.command(keyCode: letterKey, characters: "D", shift: true) == .ignore)
        #expect(model.command(keyCode: letterKey, characters: "S", shift: true) == .ignore)
    }

    @Test func backHighlightsTheActionUsed() {
        var model = model
        model.highlight(.fixGrammar)
        #expect(model.highlightedAction == .fixGrammar)
    }
}

@MainActor
struct ReadTextPopupStateTests {
    @Test func theListCanChangeWithoutLosingTheText() {
        let model = ActionMenuModel(actions: AppAction.readTextActions, translateTitle: "x")
        var moved = model
        moved.moveHighlight(by: 1)
        let state = PopupState.readText("Hello", model)
        #expect(state.menuModel == model)
        #expect(state.text == "Hello")
        #expect(state.replacingMenuModel(moved) == .readText("Hello", moved))
        #expect(PopupState.loading.replacingMenuModel(moved) == .loading)
        #expect(PopupState.loading.menuModel == nil)
    }
}

@MainActor
struct ActionMenuTitleTests {
    @Test func translateItemNamesTheTarget() {
        var preferences = TranslationPreferences()
        preferences.target = .vietnamese
        #expect(AppDelegate.translateTitle(for: preferences) == "Translate to Vietnamese")
    }

    @Test func actionMenuHotkeyDefaultsToOptionE() {
        #expect(HotKeyAction.actionMenu.defaultShortcut.displayString == "⌥E")
        #expect(HotKeyAction.actionMenu.fallbackShortcut.displayString == "⌃⌥E")
        #expect(HotKeyAction.actionMenu.title == "Action menu")
    }
}

@MainActor
struct LanguageChooserTests {
    @Test func recentLanguagesComeFirstAndTheLatestIsHighlighted() {
        let chooser = LanguageChooser(recents: [.english, .japanese])
        #expect(chooser.sections.map { $0.title } == ["Recent", "All languages"])
        #expect(chooser.highlightedLanguage == .english)
        chooser.moveHighlight(by: 1)
        #expect(chooser.highlightedLanguage == .japanese)
    }

    @Test func searchFiltersAndResetsTheHighlight() {
        let chooser = LanguageChooser(recents: [.english])
        chooser.moveHighlight(by: 3)
        chooser.query = "tieng"
        #expect(chooser.rows == [.vietnamese])
        #expect(chooser.highlightedLanguage == .vietnamese)
        chooser.query = "klingon"
        #expect(chooser.rows.isEmpty)
        #expect(chooser.highlightedLanguage == nil)
    }

    @Test func withoutRecentsTheListStartsAtTheTop() {
        let chooser = LanguageChooser(recents: [])
        #expect(chooser.sections.count == 1)
        #expect(chooser.highlightedLanguage == Language.sortedByName.first)
        chooser.moveHighlight(by: -1)
        #expect(chooser.highlightedLanguage == Language.sortedByName.first)
    }
}

struct RecentLanguagesTests {
    @Test func keepsTheLastThreeMostRecentFirst() {
        let recents = RecentLanguages(defaults: UserDefaults(suiteName: "TransPopTests-\(UUID().uuidString)")!)
        recents.add(.english)
        recents.add(.japanese)
        recents.add(.french)
        recents.add(.english)
        #expect(recents.languages == [.english, .french, .japanese])
        recents.add(.korean)
        #expect(recents.languages == [.korean, .english, .french])
    }
}

@MainActor
struct MenuSymbolTests {
    /// A name macOS doesn't have gives no icon, and that item's title would be out of line.
    @Test func everyMenuItemsSymbolExists() {
        for name in AppAction.allCases.map(\.symbol) + StatusMenuController.Symbol.allCases.map(\.rawValue) {
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name)")
        }
    }

    /// One size and the same room on both sides of the shape, or the icons aren't on one line.
    @Test func everyMenuIconIsCentered() throws {
        let names = Set(AppAction.allCases.map(\.symbol) + StatusMenuController.Symbol.allCases.map(\.rawValue))
        var sizes: Set<CGFloat> = []
        for name in names {
            let image = try #require(StatusMenuController.image(name))
            sizes.insert(image.size.width)
            #expect(image.isTemplate)
            #expect(image.representations.count == 2) // 1x and 2x displays
            for case let bitmap as NSBitmapImageRep in image.representations {
                let shape = try #require(StatusMenuController.shapeColumns(of: bitmap))
                let left = shape.lowerBound, right = bitmap.pixelsWide - 1 - shape.upperBound
                #expect(abs(left - right) <= 1, "\(name): \(left) and \(right) pixels")
            }
        }
        #expect(sizes.count == 1)
    }
}

import AppKit
import WaypointCore

/// Fork (halcyon-hermes): picks the library's launch rows. One checkbox per
/// installed game, plus one per WoW license under native WoW games, so
/// "World of Warcraft · WoW1" and "· WoW2" can be rows of their own and run
/// side by side. Nothing picked shows every game, as upstream does.
@MainActor
final class LibraryPicksSheet: NSViewController {
    private let model: AppModel
    private var boxes: [(box: NSButton, pick: LibraryPick)] = []

    init(model: AppModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        let title = NSTextField.label(.title2)
        title.font = .boldSystemFont(ofSize: title.font?.pointSize ?? 17)
        title.stringValue = "Edit Library"
        let intro = NSTextField(wrappingLabelWithString:
            "Choose the rows to show. A WoW account row always plays on that account, also while another copy of the game runs.")
        intro.textColor = .secondaryLabelColor

        var views: [NSView] = [title, intro]
        let picks = model.libraryPicks
        let games = model.games.filter { !$0.install.isLegacyClient && $0.isInstalled }
        for game in games {
            let plain = LibraryPick(uid: game.id)
            // Nothing picked yet: the library shows each game once.
            views.append(checkbox(game.displayName, pick: plain, on: picks.isEmpty || picks.contains(plain)))
            let licenses = model.licenseChoices(for: game)
            for license in licenses {
                let pick = LibraryPick(uid: game.id, license: license)
                let box = checkbox("\(game.displayName) · \(WoWAccountSheet.title(for: license, among: licenses))",
                                   pick: pick, on: picks.contains(pick))
                let indented = NSStackView(views: [box])
                indented.edgeInsets = NSEdgeInsets(top: 0, left: 20, bottom: 0, right: 0)
                views.append(indented)
            }
            if licenses.isEmpty, model.offersWoWAccounts(game) {
                let hint = NSTextField(wrappingLabelWithString: "For a row per WoW account, use Find WoW Accounts… in this game’s menu first.")
                hint.textColor = .secondaryLabelColor
                hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
                let indented = NSStackView(views: [hint])
                indented.edgeInsets = NSEdgeInsets(top: 0, left: 20, bottom: 0, right: 0)
                views.append(indented)
            }
        }

        let showAll = NSButton(title: "Show All Games", target: self, action: #selector(showAll))
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        let save = NSButton(title: "Save", target: self, action: #selector(save))
        save.keyEquivalent = "\r"
        let buttons = NSStackView()
        buttons.setViews([showAll], in: .leading)
        buttons.setViews([cancel, save], in: .trailing)
        views.append(buttons)

        let stack = NSStackView.column(views, spacing: 10)
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        NSLayoutConstraint.activate([
            stack.widthAnchor.constraint(equalToConstant: 440),
            intro.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40),
        ])
        view = stack
    }

    private func checkbox(_ title: String, pick: LibraryPick, on: Bool) -> NSButton {
        let box = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        box.state = on ? .on : .off
        boxes.append((box, pick))
        return box
    }

    @objc private func showAll() {
        model.libraryPicks = LibraryPicks()
        dismiss(nil)
    }

    @objc private func cancel() { dismiss(nil) }

    @objc private func save() {
        let chosen = boxes.filter { $0.box.state == .on }.map(\.pick)
        // Each game once (or nothing ticked) is what showing all looks like.
        let plainOnly = chosen.allSatisfy { $0.license == nil } && boxes.filter { $0.pick.license == nil }.allSatisfy { $0.box.state == .on }
        model.libraryPicks = chosen.isEmpty || plainOnly ? LibraryPicks() : LibraryPicks(chosen)
        dismiss(nil)
    }
}

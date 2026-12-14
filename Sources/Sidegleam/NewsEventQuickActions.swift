import AppKit
import SwiftUI

/// Decisions behind the inline event row actions, kept free of views for tests.
enum NewsEventQuickAction {
    enum Saved: Equatable {
        case unsaved
        case saved(NewsSavedEvents.Entry)
        /// The same event ID is saved with another snapshot. Never removable or reported as saved from this row.
        case otherVersion
    }

    struct Source: Equatable {
        let url: URL
        let host: String
        let sourceTitle: String

        func help(chinese: Bool) -> String {
            let name = sourceTitle.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let origin = name.isEmpty ? host : name + " · " + host
            return (chinese ? "打开首条原文 · " : "Open first source · ") + origin
        }
    }

    static func saved(_ event: NewsRankedEvent, entry: NewsSavedEvents.Entry?) -> Saved {
        guard let entry, entry.id == event.id else { return .unsaved }
        return entry.matches(event) ? .saved(entry) : .otherVersion
    }

    /// First member in displayed order with an http(s) link and a non-empty host.
    @MainActor static func firstSource(_ event: NewsRankedEvent) -> Source? {
        for member in event.members {
            guard let raw = member.link, let url = URL(string: raw).flatMap(NewsView.webURL),
                  let host = url.host else { continue }
            return Source(url: url, host: host, sourceTitle: member.sourceTitle)
        }
        return nil
    }
}

/// Decisions behind the inline single-story actions in the feed and Saved lists, kept free of views for tests.
enum NewsStoryQuickAction {
    struct State: Equatable {
        /// The bookmark the star removes after confirmation; nil saves. Feed rows require a full metadata match,
        /// so a reused ID or changed link is offered as a separate save, like the reader.
        let bookmark: SavedNewsItem?
        /// Only an `http`/`https` link with a host.
        let url: URL?

        func openHelp(chinese: Bool) -> String? {
            guard let host = url?.host else { return nil }
            return (chinese ? "打开原文 · " : "Open source · ") + host
        }
    }

    static func feed(_ item: NewsItem, saved: [SavedNewsItem]) -> State {
        let member = NewsRankedMember(item: item)
        return State(bookmark: saved.first { $0.matches(member) }, url: item.openableURL)
    }

    /// A Saved row acts on its own snapshot, never on the current feed entry with the same ID.
    @MainActor static func saved(_ saved: SavedNewsItem) -> State {
        State(bookmark: saved, url: saved.link.flatMap { URL(string: $0) }.flatMap(NewsView.webURL))
    }
}

/// One inline row button: a fixed slot that only fades, so hidden buttons take no clicks and never shift layout.
struct NewsRowActionButton<Control: Hashable>: View {
    static var size: CGFloat { 20 }
    static var gap: CGFloat { 2 }
    /// Trailing padding that reserves room for `slots` buttons on a caption line.
    static func reserved(_ slots: Int) -> CGFloat { CGFloat(slots) * size + CGFloat(max(slots - 1, 0)) * gap + 4 }

    let icon: String
    let tint: Color
    let label: String
    let control: Control
    let focus: FocusState<Control?>.Binding
    let visible: Bool
    let perform: () -> Void

    var body: some View {
        Button(action: perform) {
            Image(systemName: icon)
                .font(.caption.weight(.medium)).foregroundStyle(tint)
                .frame(width: Self.size, height: Self.size)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .focused(focus, equals: control)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityHidden(!visible)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
    }
}

/// Feed or Saved story row with the same trailing star and source arrow as event rows, on its source/time line.
/// Hover, selection or keyboard focus reveal them; a saved story keeps its filled star.
struct NewsStoryActionRow<Header: View, Meta: View, Footer: View>: View {
    let chinese: Bool
    let selected: Bool
    let state: NewsStoryQuickAction.State
    /// Saves, or asks through the usual confirmation before unsaving `state.bookmark`.
    let toggle: () -> Void
    @ViewBuilder let header: Header
    @ViewBuilder let meta: Meta
    @ViewBuilder let footer: Footer
    @State private var hovering = false
    @FocusState private var focus: Control?

    private enum Control: Hashable { case save, open }
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        let showing = hovering || selected || focus != nil
        let saved = state.bookmark != nil
        VStack(alignment: .leading, spacing: 3) {
            header
            meta
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, NewsRowActionButton<Control>.reserved(state.url == nil ? 1 : 2))
                .overlay(alignment: .trailing) {
                    HStack(spacing: NewsRowActionButton<Control>.gap) {
                        NewsRowActionButton(icon: saved ? "star.fill" : "star", tint: saved ? .yellow : .secondary,
                                            label: saved ? t("Saved story · Unsave…", "已收藏 · 取消收藏…")
                                                : t("Save story · keeps title, source, date and link locally", "收藏 · 本机保留标题、来源、日期和链接"),
                                            control: .save, focus: $focus, visible: saved || showing, perform: toggle)
                        if let url = state.url, let help = state.openHelp(chinese: chinese) {
                            NewsRowActionButton(icon: "arrow.up.right.square", tint: .secondary, label: help, control: .open,
                                                focus: $focus, visible: showing) { NSWorkspace.shared.open(url) }
                        }
                    }
                }
            footer
        }
        .onHover { hovering = $0 }
        .accessibilityActions {
            Button(saved ? t("Unsave story…", "取消收藏…") : t("Save story", "收藏新闻"), action: toggle)
            if let url = state.url, let help = state.openHelp(chinese: chinese) { Button(help) { NSWorkspace.shared.open(url) } }
        }
    }
}

/// Event row with small trailing actions on its caption line. The width is always reserved, so hover,
/// selection and focus only change opacity, never layout. Hidden buttons take no clicks.
struct NewsEventActionRow<Header: View, Meta: View>: View {
    let chinese: Bool
    let spacing: CGFloat
    let selected: Bool
    let saved: NewsEventQuickAction.Saved
    let source: NewsEventQuickAction.Source?
    /// Replaces the default save hint, e.g. a company drawer naming the whole event's article count.
    var saveLabel: String? = nil
    let save: () -> Void
    let remove: (NewsSavedEvents.Entry) -> Void
    @ViewBuilder let header: Header
    @ViewBuilder let meta: Meta
    @State private var hovering = false
    @FocusState private var focus: Control?

    private enum Control: Hashable { case save, open }
    private let size = NewsRowActionButton<Control>.size
    private let gap = NewsRowActionButton<Control>.gap
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        let showing = hovering || selected || focus != nil
        let slots = CGFloat(source == nil ? 1 : 2)
        VStack(alignment: .leading, spacing: spacing) {
            header
            meta
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, slots * size + (slots - 1) * gap + 4)
                .overlay(alignment: .trailing) {
                    HStack(spacing: gap) {
                        saveSlot(showing)
                        if let source {
                            action("arrow.up.right.square", tint: .secondary, label: source.help(chinese: chinese), control: .open, visible: showing) {
                                NSWorkspace.shared.open(source.url)
                            }
                        }
                    }
                }
        }
        .onHover { hovering = $0 }
        .accessibilityActions {
            switch saved {
            case .unsaved: Button(t("Save event", "收藏事件"), action: save)
            case .saved(let entry): Button(t("Remove saved event…", "移除收藏事件…")) { remove(entry) }
            case .otherVersion: EmptyView()
            }
            if let source { Button(source.help(chinese: chinese)) { NSWorkspace.shared.open(source.url) } }
        }
    }

    @ViewBuilder private func saveSlot(_ showing: Bool) -> some View {
        switch saved {
        case .unsaved:
            action("star", tint: .secondary, label: saveLabel ?? t("Save event · keeps all source titles and links locally", "收藏整组 · 本机保留全部来源标题和链接"),
                   control: .save, visible: showing, perform: save)
        case .saved(let entry):
            action("star.fill", tint: .yellow, label: t("Saved event · Remove…", "已收藏整组 · 移除…"), control: .save, visible: true) { remove(entry) }
        case .otherVersion:
            let label = t("Another version of this event is saved. Review it in Saved events.", "已收藏此事件的另一版本，可在“收藏事件”中查看。")
            Image(systemName: "star.leadinghalf.filled")
                .font(.caption).foregroundStyle(.orange)
                .frame(width: size, height: size)
                .help(label)
                .accessibilityLabel(label)
        }
    }

    private func action(_ icon: String, tint: Color, label: String, control: Control, visible: Bool, perform: @escaping () -> Void) -> some View {
        NewsRowActionButton(icon: icon, tint: tint, label: label, control: control, focus: $focus, visible: visible, perform: perform)
    }
}

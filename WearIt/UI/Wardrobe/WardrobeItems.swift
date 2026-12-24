import SwiftUI

//
//  WardrobeItems.swift
//  WearIt
//
//  One garment on a rail or in the grid. Each is its own view, compared by what
//  it shows: opening an item changes the navigation path, which redraws the
//  wardrobe screen, and that must not rebuild every garment and its menu.
//

// MARK: - Navigation

enum WardrobeRoute: Hashable {
    /// `source` names the tapped photo, for the zoom into the page.
    case garment(Garment, source: String)
    case edit(Garment)
    case photo(Garment, GarmentPhotoTool)
    case shelf(WardrobeShelf)
    case unavailable

    var showsGarment: Bool {
        switch self {
        case .garment, .edit, .photo: return true
        case .shelf, .unavailable: return false
        }
    }
}

// MARK: - Actions

enum WardrobeItemAction {
    case replaceInPlanner
    case makeAvailable
    /// nil = until the user says otherwise.
    case makeUnavailable(days: Int?)
    case photo(GarmentPhotoTool)
    case delete
}

/// The long-press menu of an item, also the "…" menu of its page. A view of its
/// own, so its labels are only made when the menu opens.
struct WardrobeItemMenu: View {
    let garment: Garment
    let onAction: (WardrobeItemAction) -> Void

    var body: some View {
        Button {
            onAction(.replaceInPlanner)
        } label: {
            Label(String(localized: "planner_replace_single_item"), systemImage: "arrow.triangle.2.circlepath")
        }

        if garment.isCurrentlyUnavailable {
            Button {
                onAction(.makeAvailable)
            } label: {
                Label(String(localized: "planner_mark_available_now"), systemImage: "checkmark.circle")
            }
        } else {
            Menu {
                Button(String(localized: "planner_unavailable_1d")) { onAction(.makeUnavailable(days: 1)) }
                Button(String(localized: "planner_unavailable_2d")) { onAction(.makeUnavailable(days: 2)) }
                Button(String(localized: "planner_unavailable_1w")) { onAction(.makeUnavailable(days: 7)) }
                Button(String(localized: "wardrobe_snooze_2w")) { onAction(.makeUnavailable(days: 14)) }
                Button(String(localized: "wardrobe_snooze_1m")) { onAction(.makeUnavailable(days: 30)) }
                Divider()
                Button(String(localized: "planner_mark_unavailable_now"), role: .destructive) {
                    onAction(.makeUnavailable(days: nil))
                }
            } label: {
                Label(String(localized: "wardrobe_snooze_menu"), systemImage: "moon.zzz")
            }
        }

        Button {} label: {
            Label(lastWornText, systemImage: "clock")
        }
        .disabled(true)

        Divider()
        photoToolButton(.subject, title: "photo_tool_select_subject", icon: "person.crop.rectangle")
        photoToolButton(.findPhoto, title: "photo_tool_find_photo", icon: "photo.badge.magnifyingglass")
        photoToolButton(.polish, title: "photo_tool_polish", icon: "face.dashed")
        Divider()

        Button(role: .destructive) {
            onAction(.delete)
        } label: {
            Label(String(localized: "action_delete"), systemImage: "trash")
        }
    }

    private func photoToolButton(_ tool: GarmentPhotoTool, title: LocalizedStringKey, icon: String) -> some View {
        Button {
            onAction(.photo(tool))
        } label: {
            Label(title, systemImage: icon)
        }
    }

    private var lastWornText: String {
        guard let date = garment.lastWorn else { return String(localized: "planner_never_worn") }
        let days = max(0, Calendar.current.dateComponents([.day], from: date, to: Date()).day ?? 0)
        let daysText = String(format: NSLocalizedString("planner_days_ago_format", comment: ""), days)
        return String(format: NSLocalizedString("planner_last_worn_format", comment: ""), daysText)
    }
}

// MARK: - Text

extension Garment {
    /// Season, fit and size in one line.
    var wardrobeMetaLine: String {
        var parts: [String] = []
        if let season = SeasonSuitability.label(for: seasons) { parts.append(season) }
        if let fit = fitTag?.title { parts.append(fit) }
        if let size = sizeOption?.title { parts.append(size) }
        return parts.isEmpty ? String(localized: "garment_meta_default") : parts.joined(separator: " · ")
    }

    var wardrobeAccessibilityLabel: String {
        var parts = [displayTitle, wardrobeMetaLine]
        if isCurrentlyUnavailable {
            parts.append(String(localized: "unavailable_segment_unavailable"))
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Items

/// Answers the finger right away, before the page opens.
private struct WardrobePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A garment on a rail: the photo only.
/// `onAction` isn't compared, so it must not rely on values that change with the screen.
struct WardrobeShelfItem: View, Equatable {
    let garment: Garment
    let slot: CGSize
    let hangs: Bool
    let namespace: Namespace.ID
    let onAction: (WardrobeItemAction) -> Void

    static func == (lhs: WardrobeShelfItem, rhs: WardrobeShelfItem) -> Bool {
        lhs.garment === rhs.garment && lhs.slot == rhs.slot && lhs.hangs == rhs.hangs && lhs.namespace == rhs.namespace
    }

    var body: some View {
        let source = "rail-\(garment.id.uuidString)"
        NavigationLink(value: WardrobeRoute.garment(garment, source: source)) {
            WardrobePhoto(source: .init(garment), isUnavailable: garment.isCurrentlyUnavailable) {
                CloudKitImageSyncService.shared.ensureLocalMainImage(for: garment)
            }
            .matchedTransitionSource(id: source, in: namespace)
            .frame(width: slot.width, height: slot.height, alignment: hangs ? .top : .bottom)
            .contentShape(Rectangle())
        }
        .buttonStyle(WardrobePressStyle())
        .contextMenu { WardrobeItemMenu(garment: garment, onAction: onAction) }
        .accessibilityLabel(garment.wardrobeAccessibilityLabel)
    }
}

/// A garment in the grid: the photo, its name and a menu button.
/// `onAction` isn't compared, so it must not rely on values that change with the screen.
struct WardrobeGridItem: View, Equatable {
    let garment: Garment
    /// Keeps the zoom apart when the same garment is on the screen below.
    let screen: String
    let namespace: Namespace.ID
    let onAction: (WardrobeItemAction) -> Void

    static func == (lhs: WardrobeGridItem, rhs: WardrobeGridItem) -> Bool {
        lhs.garment === rhs.garment && lhs.screen == rhs.screen && lhs.namespace == rhs.namespace
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            NavigationLink(value: WardrobeRoute.garment(garment, source: source)) { tile }
                .buttonStyle(WardrobePressStyle())
                .accessibilityLabel(garment.wardrobeAccessibilityLabel)
            Menu {
                WardrobeItemMenu(garment: garment, onAction: onAction)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(String(localized: "photo_tool_item_actions"))
        }
        .frame(maxWidth: .infinity)
        .contextMenu { WardrobeItemMenu(garment: garment, onAction: onAction) }
    }

    private var source: String { "\(screen)-\(garment.id.uuidString)" }

    private var tile: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    WardrobePhoto(source: .init(garment), isUnavailable: garment.isCurrentlyUnavailable) {
                        CloudKitImageSyncService.shared.ensureLocalMainImage(for: garment)
                    }
                    .matchedTransitionSource(id: source, in: namespace)
                }
            VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                Text(garment.displayTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2, reservesSpace: true)
                Text(garment.wardrobeMetaLine)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            // Room for the actions button in the corner.
            .padding(.trailing, 36)
        }
        .contentShape(Rectangle())
    }
}

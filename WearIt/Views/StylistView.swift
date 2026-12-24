import SwiftUI
import SwiftData

/// "My stylist": pick a character and tune it. Starts from what the profile and the
/// wardrobe already say, and asks only for what is missing.
struct StylistView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var profile: UserProfile

    @Query private var allGarments: [Garment]

    @State private var suggested: Stylist.Character?
    @State private var knownDepartment: ShopDepartment?
    @State private var original: Stylist?
    @State private var didLoad = false
    @State private var didRestyle = false

    /// Pieces people often rule out.
    private static let ruledOutTypes: [ItemType] = [
        .tank, .polo, .hoodie, .blouse, .shorts, .skirt, .dress, .leggings, .joggers, .sweatpants,
        .heels, .sandals, .boots, .loafers, .blazer, .tie, .cap, .hat
    ]

    private var garments: [Garment] {
        allGarments.filter { $0.ownerID == nil || $0.ownerID == profile.id }
    }

    private var department: ShopDepartment {
        let chosen = profile.shoppingPreferences.department
        return chosen == .automatic ? (knownDepartment ?? .automatic) : chosen
    }

    var body: some View {
        ScrollView {
            VStack(spacing: DS.Spacing.lg) {
                if department == .automatic || profile.workDressCode == nil { missingSection }
                characterSection
                if profile.stylist != nil {
                    tuningSection
                    avoidSection
                    restyleSection
                }
                knownSection
                Text(String(localized: "stylist_footer"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DS.Spacing.xs)
            }
            .padding(.horizontal, DS.Spacing.md)
            .padding(.top, DS.Spacing.sm)
            .padding(.bottom, DS.Spacing.lg)
        }
        .scrollContentBackground(.hidden)
        .navigationTitle(String(localized: "stylist_title"))
        .compactNavBar()
        .onAppear(perform: load)
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { save() }
        }
        .onDisappear(perform: save)
    }

    private func load() {
        guard !didLoad else { return }
        didLoad = true
        original = profile.stylist
        knownDepartment = ShoppingPreferences.resolvedDepartment(
            profile: profile, garments: garments, feedback: ShopFeedbackStore.shared).department
        suggested = StylistRules.closest(to: garments, department: department)
    }

    /// Edits stay in memory until leaving the screen: one CloudKit push, not one per tap.
    private func save() {
        guard context.hasChanges else { return }
        try? context.save()
    }

    // MARK: - What is still missing

    private var missingSection: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            DSSectionHeader(String(localized: "stylist_missing_title"), icon: "questionmark.bubble")
            if department == .automatic {
                Text(String(localized: "stylist_department_question"))
                    .font(.subheadline)
                HStack(spacing: DS.Spacing.xs) {
                    ForEach([ShopDepartment.women, .men, .all]) { option in
                        chip(option.stylistTitle, isSelected: false) { setDepartment(option) }
                    }
                }
            }
            if profile.workDressCode == nil {
                Text(String(localized: "onboarding_work_label"))
                    .font(.subheadline)
                chipGrid {
                    ForEach(WorkDressCode.allCases) { code in
                        chip(code.title, isSelected: false) { setWorkDressCode(code) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    // MARK: - Characters

    private var characterSection: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            DSSectionHeader(String(localized: "stylist_choose_title"), icon: "person.crop.square")
            ForEach(Stylist.Character.allCases) { character in
                characterRow(character)
                if character != Stylist.Character.allCases.last { Divider() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    private func characterRow(_ character: Stylist.Character) -> some View {
        let isSelected = profile.stylist?.character == character
        return Button {
            DS.haptic(0.4)
            choose(character)
        } label: {
            HStack(spacing: DS.Spacing.sm) {
                Image(systemName: character.icon)
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(character.title)
                        .font(.subheadline.weight(.semibold))
                    Text(character.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if character == suggested {
                        Text(String(localized: "stylist_suggested"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Tapping the chosen one again lets the stylist go; changing keeps the tuning.
    private func choose(_ character: Stylist.Character) {
        withAnimation(DS.Animation.standard) {
            didRestyle = false
            guard var stylist = profile.stylist else {
                profile.stylist = Stylist(character: character)
                return
            }
            if stylist.character == character {
                profile.stylist = nil
                return
            }
            stylist.character = character
            if stylist.accent == character { stylist.accent = nil }
            profile.stylist = stylist
        }
    }

    // MARK: - Tuning

    private func binding<Value>(_ path: WritableKeyPath<Stylist, Value>, default fallback: Value) -> Binding<Value> {
        Binding {
            profile.stylist?[keyPath: path] ?? fallback
        } set: { value in
            guard var stylist = profile.stylist else { return }
            stylist[keyPath: path] = value
            profile.stylist = stylist
            didRestyle = false
        }
    }

    private var tuningSection: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            DSSectionHeader(String(localized: "stylist_tune_title"), icon: "slider.horizontal.3")
            HStack {
                Text(String(localized: "stylist_accent_label"))
                    .font(.subheadline)
                Spacer()
                Picker(String(localized: "stylist_accent_label"), selection: binding(\.accent, default: nil)) {
                    Text(String(localized: "stylist_accent_none")).tag(Stylist.Character?.none)
                    ForEach(Stylist.Character.allCases.filter { $0 != profile.stylist?.character }) { character in
                        Text(character.title).tag(Stylist.Character?.some(character))
                    }
                }
                .pickerStyle(.menu)
            }
            Divider()
            Text(String(localized: "stylist_daring_label"))
                .font(.subheadline)
            Picker(String(localized: "stylist_daring_label"), selection: binding(\.daring, default: .balanced)) {
                ForEach(Stylist.Daring.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Divider()
            HStack {
                Text(String(localized: "stylist_fit_label"))
                    .font(.subheadline)
                Spacer()
                Picker(String(localized: "stylist_fit_label"), selection: binding(\.fit, default: nil)) {
                    Text(String(localized: "stylist_fit_auto")).tag(Stylist.Fit?.none)
                    ForEach(Stylist.Fit.allCases) { Text($0.title).tag(Stylist.Fit?.some($0)) }
                }
                .pickerStyle(.menu)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    private var avoidSection: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            DSSectionHeader(String(localized: "stylist_avoid_title"), icon: "nosign")
            DisclosureGroup {
                chipGrid {
                    ForEach(ColorTag.allCases) { color in
                        let isSelected = profile.stylist?.avoidColors.contains(color) == true
                        chip(color.title, isSelected: isSelected) { toggle(color, in: \.avoidColors) }
                    }
                }
                .padding(.vertical, DS.Spacing.xs)
            } label: {
                avoidLabel(String(localized: "stylist_avoid_colors"), count: profile.stylist?.avoidColors.count ?? 0)
            }
            Divider()
            DisclosureGroup {
                chipGrid {
                    ForEach(offeredTypes) { type in
                        let isSelected = profile.stylist?.avoidTypes.contains(type) == true
                        chip(type.title, isSelected: isSelected) { toggle(type, in: \.avoidTypes) }
                    }
                }
                .padding(.vertical, DS.Spacing.xs)
            } label: {
                avoidLabel(String(localized: "stylist_avoid_types"), count: profile.stylist?.avoidTypes.count ?? 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    /// A men's wardrobe isn't asked about heels, unless they own some or already ruled them out.
    private var offeredTypes: [ItemType] {
        guard department == .men else { return Self.ruledOutTypes }
        let relevant = Set(garments.compactMap(\.itemType)).union(profile.stylist?.avoidTypes ?? [])
        let womens: Set<ItemType> = [.blouse, .skirt, .dress, .leggings, .heels]
        return Self.ruledOutTypes.filter { !womens.contains($0) || relevant.contains($0) }
    }

    private func toggle<Value: Equatable>(_ value: Value, in path: WritableKeyPath<Stylist, [Value]>) {
        let list = binding(path, default: [])
        if list.wrappedValue.contains(value) {
            list.wrappedValue.removeAll { $0 == value }
        } else {
            list.wrappedValue.append(value)
        }
    }

    private func avoidLabel(_ title: String, count: Int) -> some View {
        HStack {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(Color.primary)
            Spacer()
            if count > 0 {
                Text(count, format: .number)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Restyle

    @ViewBuilder
    private var restyleSection: some View {
        if profile.stylist != original || didRestyle {
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                Button {
                    save()
                    didRestyle = true
                    original = profile.stylist
                    NotificationCenter.default.post(
                        name: .calendarUnderstandingChanged,
                        object: nil,
                        userInfo: ["replanAllDays": true]
                    )
                } label: {
                    Label(String(localized: didRestyle ? "stylist_restyled" : "stylist_restyle"),
                          systemImage: didRestyle ? "checkmark" : "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .disabled(didRestyle)
                Text(String(localized: "stylist_restyle_detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCard()
        }
    }

    // MARK: - From the profile

    private var knownSection: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            DSSectionHeader(String(localized: "stylist_known_title"), icon: "person.text.rectangle")
            if department != .automatic {
                knownRow(String(localized: "stylist_department_label")) {
                    Picker(String(localized: "stylist_department_label"),
                           selection: Binding(get: { department }, set: setDepartment)) {
                        ForEach([ShopDepartment.women, .men, .all]) { Text($0.stylistTitle).tag($0) }
                    }
                    .pickerStyle(.menu)
                }
                Divider()
            }
            if let code = profile.workDressCode {
                knownRow(String(localized: "stylist_work_label")) {
                    Picker(String(localized: "stylist_work_label"),
                           selection: Binding(get: { code }, set: setWorkDressCode)) {
                        ForEach(WorkDressCode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu)
                }
                Divider()
            }
            NavigationLink {
                MySizesView(profile: profile)
                    .withLocalAppBackdrop()
            } label: {
                knownRow(String(localized: "my_sizes_title")) {
                    Text(MySizesView.summary(for: profile) ?? String(localized: "my_sizes_not_set"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.forward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    private func knownRow(_ title: String, @ViewBuilder value: () -> some View) -> some View {
        HStack(spacing: DS.Spacing.xs) {
            Text(title)
                .font(.subheadline)
            Spacer(minLength: DS.Spacing.sm)
            value()
        }
        .frame(minHeight: 44)
    }

    private func setDepartment(_ department: ShopDepartment) {
        withAnimation(DS.Animation.standard) {
            profile.shoppingPreferences.department = department
            knownDepartment = department
        }
        suggested = StylistRules.closest(to: garments, department: department)
    }

    private func setWorkDressCode(_ code: WorkDressCode) {
        guard code != profile.workDressCode else { return }
        withAnimation(DS.Animation.standard) { profile.workDressCode = code }
        save()
        // Same as Settings: work days get a fresh look.
        NotificationCenter.default.post(
            name: .calendarUnderstandingChanged,
            object: nil,
            userInfo: ["replanWorkDays": true]
        )
    }

    // MARK: - Pieces

    private func chipGrid(@ViewBuilder _ content: () -> some View) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: DS.Spacing.xs)], spacing: DS.Spacing.xs) {
            content()
        }
    }

    private func chip(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            DS.haptic(0.3)
            action()
        } label: {
            Text(title)
                .font(.footnote.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .foregroundStyle(isSelected ? DS.Accent.onFill : Color.primary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.horizontal, 6)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .fill(isSelected ? Color.accentColor : Color.secondary.opacity(0.12))
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

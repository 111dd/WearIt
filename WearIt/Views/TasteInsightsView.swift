import SwiftUI
import SwiftData

/// "What I learned about you": the taste model's beliefs in plain words, whether it already
/// shapes recommendations, and a way to say "that's not me".
struct TasteInsightsView: View {
    @Environment(\.modelContext) private var context
    let profileID: UUID

    @State private var entry: TasteModelStore.Entry?
    @State private var insights: [TasteInsight] = []
    @State private var muted: Set<String> = []
    @State private var isLoading = true

    var body: some View {
        ScrollView {
            VStack(spacing: DS.Spacing.lg) {
                statusSection
                insightSection(String(localized: "taste_likes_title"), icon: "hand.thumbsup",
                               items: insights.filter(\.isLiked))
                insightSection(String(localized: "taste_dislikes_title"), icon: "hand.thumbsdown",
                               items: insights.filter { !$0.isLiked })
                mutedSection
                Text(String(localized: "taste_footer"))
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
        .navigationTitle(String(localized: "taste_title"))
        .compactNavBar()
        .task { await reload(training: false) }
    }

    // MARK: - Status

    private var statusSection: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            DSSectionHeader(String(localized: "taste_status_title"), icon: "brain")
            if isLoading {
                ProgressView()
            } else {
                Text(statusText)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                if let trial = entry?.trial, trial.questions >= TasteTrial.minimumQuestions {
                    Text(String(format: NSLocalizedString("taste_status_score_format", comment: ""),
                                percent(trial.taste), percent(trial.current)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let trial = entry?.trial, trial.questions > 0 {
                    Text(String(format: NSLocalizedString("taste_status_progress_format", comment: ""),
                                trial.questions, TasteTrial.minimumQuestions))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    private var statusText: String {
        guard let entry, entry.model.exampleCount >= LookCuriosity.minimumExamples else {
            return String(localized: "taste_status_new")
        }
        return entry.isActive ? String(localized: "taste_status_active") : String(localized: "taste_status_learning")
    }

    private func percent(_ value: Double) -> Int { Int((value * 100).rounded()) }

    // MARK: - Insights

    @ViewBuilder
    private func insightSection(_ title: String, icon: String, items: [TasteInsight]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                DSSectionHeader(title, icon: icon)
                ForEach(items.prefix(8)) { insight in
                    HStack(spacing: DS.Spacing.sm) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(insight.text)
                                .font(.subheadline.weight(.medium))
                                .fixedSize(horizontal: false, vertical: true)
                            Text(String(localized: insight.confidence >= 0.95 ? "taste_sure" : "taste_fairly_sure"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        Spacer(minLength: 0)
                        Button(String(localized: "taste_not_true")) { setMuted(insight.name, true) }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(minHeight: 44)
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("\(String(localized: "taste_not_true")), \(insight.text)"))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCard()
        }
    }

    @ViewBuilder
    private var mutedSection: some View {
        if !muted.isEmpty {
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                DSSectionHeader(String(localized: "taste_muted_title"), icon: "xmark.circle")
                ForEach(muted.sorted(), id: \.self) { name in
                    HStack(spacing: DS.Spacing.sm) {
                        Text(TasteInsight.text(for: name) ?? name)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Button(String(localized: "action_undo")) { setMuted(name, false) }
                            .font(.caption.weight(.semibold))
                            .frame(minHeight: 44)
                            .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCard()
        }
    }

    // MARK: - Actions

    private func setMuted(_ name: String, _ isMuted: Bool) {
        DS.haptic(0.4)
        TasteModelStore.setMuted(name, isMuted, profileID: profileID)
        withAnimation(DS.Animation.standard) {
            muted = TasteModelStore.muted(profileID: profileID)
            if isMuted { insights.removeAll { $0.name == name } }
        }
        Task { await reload(training: true) }
    }

    private func reload(training: Bool) async {
        await TasteModelStore.shared.refresh(context: context, force: training)
        let current = TasteModelStore.shared.entry(profileID: profileID)
        entry = current
        muted = TasteModelStore.muted(profileID: profileID)
        insights = current.map { TasteInsight.all(from: $0.model) }?.filter { !muted.contains($0.name) } ?? []
        isLoading = false
    }
}

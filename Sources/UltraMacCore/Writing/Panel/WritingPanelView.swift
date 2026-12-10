import SwiftUI

struct WritingPanelView: View {
    @Bindable var model: WritingPanelModel

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Group {
            if let problem = model.problem {
                ContentUnavailableView {
                    Label(problem, systemImage: "text.badge.checkmark")
                } actions: {
                    if let allow = model.allow {
                        Button("Allow…") { allow() }
                            .buttonStyle(.borderedProminent)
                    }
                }
            } else {
                VStack(spacing: 0) {
                    header
                    Divider()
                    Group {
                        switch model.mode {
                        case .check: checkContent
                        case .rewrite: rewriteContent
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Divider()
                    footer
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if reduceTransparency { shape.fill(Color(nsColor: .windowBackgroundColor)) }
        }
        .overlay {
            if increasedContrast { shape.strokeBorder(Color.primary.opacity(0.6), lineWidth: 1) }
        }
        .ignoresSafeArea()
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: WritingPanelController.cornerRadius, style: .continuous)
    }

    private var increasedContrast: Bool { contrast == .increased }

    // MARK: Header and footer

    private var header: some View {
        HStack(spacing: 12) {
            Picker("Mode", selection: $model.mode) {
                Text("Check").tag(WritingPanelModel.Mode.check)
                Text("Rewrite").tag(WritingPanelModel.Mode.rewrite)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer(minLength: 0)
            if let appName = model.target.appName {
                Text("Text from \(appName)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if model.mode == .check, model.canFixAll {
                Button { model.fixAll() } label: { label("Fix All", keys: "⌥⌘F") }
            }
            Spacer(minLength: 0)
            Button { model.copyCurrent() } label: { label("Copy", keys: "⌘C") }
            Button { model.commit() } label: { label(model.commitTitle, keys: "↩") }
                .buttonStyle(.borderedProminent)
        }
        .padding(12)
    }

    private func label(_ title: String, keys: String) -> some View {
        HStack(spacing: 6) {
            Text(title).lineLimit(1)
            Text(keys).font(.caption).opacity(0.7).accessibilityHidden(true)
        }
    }

    // MARK: Check

    private var checkContent: some View {
        HStack(spacing: 0) {
            ScrollView {
                Text(highlightedDraft)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            .frame(maxWidth: .infinity)
            Divider()
            issueColumn
                .frame(width: 260)
                .frame(maxHeight: .infinity)
        }
    }

    private var highlightedDraft: AttributedString {
        var text = AttributedString(model.draft)
        for issue in model.issues {
            guard let range = Range(issue.span.nsRange, in: text) else { continue }
            text[range].underlineStyle = Text.LineStyle(
                pattern: .solid, color: issue.kind == .spelling ? Look.Status.spelling : Look.Status.grammar
            )
            if issue.id == model.selectedIssueID {
                text[range].backgroundColor = Color.accentColor.opacity(increasedContrast ? 0.45 : 0.22)
            }
        }
        return text
    }

    @ViewBuilder
    private var issueColumn: some View {
        if model.issues.isEmpty {
            if model.checkState == .checking {
                ProgressView("Checking…")
            } else {
                ContentUnavailableView("No spelling or grammar mistakes found.", systemImage: "checkmark.circle")
            }
        } else {
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(spacing: 6) {
                        if model.checkState == .checking {
                            ProgressView().controlSize(.small).accessibilityLabel("Checking")
                        }
                        ForEach(model.issues) { issue in
                            row(issue).id(issue.id)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: model.selectedIssueID) { _, id in
                    if let id { scroller.scrollTo(id) }
                }
            }
        }
    }

    private func row(_ issue: WritingIssue) -> some View {
        let selected = issue.id == model.selectedIssueID
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle()
                    .fill(issue.kind == .spelling ? Look.Status.spelling : Look.Status.grammar)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(issue.flagged).fontWeight(.semibold).lineLimit(2)
                    if let message = issue.message {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(
                    "\(issue.kind == .spelling ? "Spelling" : "Grammar"): \(issue.flagged). \(issue.message ?? "")"
                )
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { model.selectedIssueID = issue.id }
                Spacer(minLength: 0)
                Menu {
                    issueActions(issue)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("More")
            }
            if issue.suggestions.isEmpty {
                Text("No suggestions.").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(Array(issue.suggestions.prefix(WritingLimits.maxSuggestions).enumerated()), id: \.offset) { index, suggestion in
                    Button {
                        model.apply(suggestion, to: issue.id)
                    } label: {
                        HStack(spacing: 6) {
                            // Number keys act on the selected issue only.
                            if selected {
                                Text("\(index + 1)").font(.caption).foregroundStyle(.secondary)
                            }
                            Text(suggestion.isEmpty ? "Delete" : suggestion).lineLimit(2)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(Look.Space.small)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lookTile(selected: selected, highContrast: increasedContrast)
        .onTapGesture { model.selectedIssueID = issue.id }
        .contextMenu { issueActions(issue) }
    }

    @ViewBuilder
    private func issueActions(_ issue: WritingIssue) -> some View {
        Button("Ignore") { model.ignore(issue.id) }
        if issue.kind == .spelling {
            Button("Add to Dictionary") { model.learn(issue.id) }
        }
    }

    // MARK: Rewrite

    private var rewriteContent: some View {
        VStack(spacing: 12) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(Array(RewriteTone.allCases.enumerated()), id: \.element) { index, tone in
                    toneButton(tone, number: index + 1)
                }
            }
            .disabled(!model.isRewriteAvailable)
            rewriteOutcome.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(16)
    }

    private func toneButton(_ tone: RewriteTone, number: Int) -> some View {
        let chosen = isShowing(tone)
        return Button {
            model.rewrite(tone)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: tone.symbol).accessibilityHidden(true)
                Text(tone.title).lineLimit(1)
                Spacer(minLength: 0)
                Text("\(number)").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 30)
            .lookTile(selected: chosen, highContrast: increasedContrast)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func isShowing(_ tone: RewriteTone) -> Bool {
        switch model.rewriteState {
        case .working(let current), .result(let current, _): current == tone
        case .failed: model.tone == tone
        case .idle, .unavailable: false
        }
    }

    @ViewBuilder
    private var rewriteOutcome: some View {
        switch model.rewriteState {
        case .idle:
            Text("Choose a tone to rewrite this text.").foregroundStyle(.secondary)
        case .working:
            VStack(spacing: 12) {
                ProgressView("Rewriting…")
                Button("Cancel") { model.cancelRewrite() }
            }
        case .result(_, let text):
            VStack(alignment: .leading, spacing: 12) {
                ScrollView {
                    Text(text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 8) {
                    Button("Use This") { model.useRewrite() }
                    Button("Try Again") { model.rewrite(model.tone) }
                }
            }
        case .failed(let message):
            VStack(spacing: 12) {
                Text(message).multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button("Try Again") { model.rewrite(model.tone) }
            }
        case .unavailable(let message):
            Text(message).multilineTextAlignment(.center).foregroundStyle(.secondary)
        }
    }
}

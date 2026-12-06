import SwiftData
import SwiftUI

enum Destination: String, Hashable, CaseIterable, Identifiable {
    case focus, log, timeline, day, insights, categories, guide, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .focus: "Focus"
        case .log: "Log"
        case .timeline: "Timeline"
        case .day: "Day"
        case .insights: "Insights"
        case .guide: "Guide"
        case .settings: "Settings"
        case .categories: "Categories"
        }
    }

    var symbol: String {
        switch self {
        case .focus: "target"
        case .log: "book.pages"
        case .timeline: "calendar.day.timeline.left"
        case .day: "square.grid.2x2"
        case .insights: "chart.bar"
        case .guide: "book"
        case .settings: "gearshape"
        case .categories: "circle.grid.3x3"
        }
    }
}

struct RootView: View {

    @Environment(AppModel.self) private var model

    @AppStorage("hasSeenGuide") private var hasSeenGuide = false
    @AppStorage("hasOnboarded") private var hasOnboarded = false
    @State private var isOnboarding = false
    @State private var destination: Destination = .focus
    @State private var notebookVisible = false

    private static let sidebarWidth: CGFloat = 216
    /// Wide enough for the widest control the centre pane holds once page and
    /// section padding are taken out — the settings duration picker. A pane
    /// whose content cannot fit its minimum renders wider than its slot, and
    /// the overflow lands under the sidebar.
    private static let centreMinimum: CGFloat = 460
    private static let timelineMinimum: CGFloat = 300
    /// Deliberately more than the sum of the pane minimums: an exact fit leaves
    /// nothing for the divider and the panes overflow their slots.
    private static let minimumWidth: CGFloat = sidebarWidth + centreMinimum + timelineMinimum + 40
    private static let minimumHeight: CGFloat = 620
    /// The presentation and its project travel together. Two separate State
    /// writes could open the sheet before its captured tab ID had updated.
    private struct SessionStartRequest: Identifiable {
        let id = UUID()
        var tabID: UUID? = nil
    }
    @State private var sessionStartRequest: SessionStartRequest?
    @State private var isOfferingBreak = false
    @AppStorage("timeline.hourHeight") private var hourHeight: Double = 60

    var body: some View {
        @Bindable var model = model

        VStack(spacing: 0) {
            HStack(spacing: 0) {
                SidebarView(selection: $destination)
                    .frame(width: Self.sidebarWidth)
                Divider()
                detail(selectedDate: $model.selectedDate)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            StatusBarView()
        }
        // Deliberately more than the sum of the pane minimums: an exact fit
        // leaves nothing for the divider and the panes overflow their slots.
        .frame(minWidth: Self.minimumWidth, minHeight: Self.minimumHeight)
        .background(WindowMinimumSize(width: Self.minimumWidth, height: Self.minimumHeight))
        .task {
            guard !hasOnboarded else { return }
            isOnboarding = true
        }
        .onChange(of: model.needsOnboarding) { _, needed in
            guard needed else { return }
            model.needsOnboarding = false
            destination = .focus
            isOnboarding = true
        }
        .sheet(isPresented: $isOnboarding) {
            OnboardingView { openGuide in
                hasOnboarded = true
                hasSeenGuide = true
                isOnboarding = false
                if openGuide { destination = .guide }
            }
            .environment(model)
            .interactiveDismissDisabled()
        }
        .sheet(item: $sessionStartRequest) { request in
            StartSessionView(preselectedLogTabID: request.tabID) { title, category, minutes, logTabID, noise, noiseEnabled in
                model.startSession(title: title, category: category, minutes: minutes,
                                   logTabID: logTabID, noise: noise, noiseEnabled: noiseEnabled)
            }
        }
        // Bound to the model, so a session finished from the menu bar or the
        // HUD raises the review here too.
        .sheet(item: $model.pendingReflection, onDismiss: {
            // Only once the review is closed: two sheets at once would put the
            // break behind the thing it is asking about.
            guard model.offersBreakAfterReview else { return }
            model.offersBreakAfterReview = false
            isOfferingBreak = true
        }) { session in
            ReflectionView(session: session, ending: model.pendingReflectionEnding)
        }
        .sheet(isPresented: $isOfferingBreak) {
            BreakPromptView(
                start: { minutes in
                    model.startBreak(minutes: minutes)
                    isOfferingBreak = false
                },
                decline: { isOfferingBreak = false }
            )
        }
    }

    @ViewBuilder
    private func detail(selectedDate: Binding<Date>) -> some View {
        Group {
            if destination == .timeline {
                // The timeline earns the whole pane when it is the destination;
                // elsewhere it stays alongside as persistent context.
                timeline(for: selectedDate.wrappedValue)
            } else if destination == .log {
                // The Log has two columns of its own — tabs and the open tab —
                // and nothing in it is about the day on the timeline.
                logPane
            } else {
                HSplitView {
                    centerPane
                        .frame(minWidth: Self.centreMinimum, idealWidth: 540)
                    timeline(for: selectedDate.wrappedValue)
                        .frame(minWidth: Self.timelineMinimum, idealWidth: 360, maxWidth: 640)
                }
            }
        }
        .toolbar { toolbar(selectedDate: selectedDate) }
    }

    @ViewBuilder
    private var centerPane: some View {
        switch destination {
        case .focus, .timeline:
            FocusPaneView(
                onStart: { sessionStartRequest = SessionStartRequest() },
                onFinish: { model.finishSession() }
            )
        case .day:
            DayReviewView(day: model.selectedDate)
        case .insights:
            InsightsView(anchor: model.selectedDate)
        case .guide:
            GuideView()
        case .settings:
            SettingsPaneView()
        case .categories:
            CategoryBreakdownView(day: model.selectedDate)
        case .log:
            logPane
        }
    }

    private var logPane: some View {
        LogPaneView(onStartSession: { tabID in
            sessionStartRequest = SessionStartRequest(tabID: tabID)
        }, onNotebookVisibilityChange: { notebookVisible = $0 })
    }

    private func timeline(for day: Date) -> some View {
        DayTimelineView(
            day: day,
            hourHeight: Binding(get: { CGFloat(hourHeight) }, set: { hourHeight = Double($0) })
        )
    }

    @ToolbarContentBuilder
    private func toolbar(selectedDate: Binding<Date>) -> some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { shift(selectedDate, by: -1) } label: {
                Image(systemName: "chevron.left")
            }
            .help("Previous day")
            .accessibilityIdentifier("toolbar.previousDay")
            .keyboardShortcut("[", modifiers: .command)

            Button { shift(selectedDate, by: 1) } label: {
                Image(systemName: "chevron.right")
            }
            .help("Next day")
            .accessibilityIdentifier("toolbar.nextDay")
            .keyboardShortcut("]", modifiers: .command)
            .disabled(Calendar.current.isDateInToday(selectedDate.wrappedValue))

            DateNavigator(date: selectedDate)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                ForEach([40.0, 60.0, 90.0, 140.0], id: \.self) { height in
                    Button {
                        hourHeight = height
                    } label: {
                        Label(zoomLabel(height), systemImage: hourHeight == height ? "checkmark" : "")
                    }
                    .accessibilityIdentifier("zoom.\(zoomLabel(height))")
                }
            } label: {
                Image(systemName: "arrow.up.and.down.text.horizontal")
            }
            .help("Timeline zoom")
            .accessibilityIdentifier("toolbar.zoom")

            Button {
                model.addBlock(on: model.selectedDate)
            } label: {
                Label("Add Block", systemImage: "plus")
            }
            .help("Add a time block")
            .accessibilityIdentifier("toolbar.addBlock")
            .keyboardShortcut(notebookVisible ? nil : KeyboardShortcut("b", modifiers: .command))

            Button {
                if model.activeSession == nil { sessionStartRequest = SessionStartRequest() }
            } label: {
                Label("Start Session", systemImage: "play.fill")
            }
            .disabled(model.activeSession != nil)
            .accessibilityIdentifier("toolbar.startSession")
            .keyboardShortcut(notebookVisible ? nil : KeyboardShortcut("n", modifiers: .command))
            .help("Start a focus session")
        }
    }

    private func zoomLabel(_ height: Double) -> String {
        switch height {
        case ..<50: "Compact"
        case ..<70: "Default"
        case ..<100: "Comfortable"
        default: "Expanded"
        }
    }

    private func shift(_ date: Binding<Date>, by days: Int) {
        let calendar = Calendar.current
        guard let moved = calendar.date(byAdding: .day, value: days, to: date.wrappedValue) else { return }
        // Never navigate into the future; there is nothing recorded there.
        let today = calendar.startOfDay(for: .now)
        date.wrappedValue = min(calendar.startOfDay(for: moved), today)
    }
}

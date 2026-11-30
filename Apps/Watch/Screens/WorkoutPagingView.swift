import FarsangCore
import SwiftUI
import WatchKit

/// The run screen's navigation, modeled on Apple's Workout app (`docs/design/watch-v4.html`): Controls on the left,
/// the workout views in the middle, which the Digital Crown scrolls between, and the system's Now Playing on the
/// right. It opens on the first workout view. The caller supplies the Controls page and each workout view.
struct WorkoutPagingView<Controls: View, Content: View>: View {
    private enum Page: Hashable {
        case controls
        case workoutViews
        case nowPlaying
    }

    private let views: [WorkoutViewKind]
    private let controls: Controls
    private let content: (WorkoutViewKind) -> Content

    @State private var page = Page.workoutViews
    @State private var selectedView: WorkoutViewKind

    init(
        views: [WorkoutViewKind],
        @ViewBuilder controls: () -> Controls,
        @ViewBuilder content: @escaping (WorkoutViewKind) -> Content
    ) {
        self.views = views
        self.controls = controls()
        self.content = content
        _selectedView = State(initialValue: views.first ?? .metrics)
    }

    var body: some View {
        TabView(selection: $page) {
            controls
                .tag(Page.controls)
            TabView(selection: $selectedView) {
                ForEach(views, id: \.self) { view in
                    content(view)
                        .tag(view)
                }
            }
            .tabViewStyle(.verticalPage)
            .tag(Page.workoutViews)
            NowPlayingView()
                .tag(Page.nowPlaying)
        }
        .tabViewStyle(.page)
    }
}

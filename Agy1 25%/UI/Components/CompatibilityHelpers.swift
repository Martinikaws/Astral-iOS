// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI

@MainActor
struct AstralNavigationHost<Route: Hashable, Root: View, Destination: View>: View {
    @Binding var path: [Route]
    private let root: @MainActor () -> Root
    private let destination: @MainActor (Route) -> Destination

    init(
        path: Binding<[Route]>,
        @ViewBuilder root: @escaping @MainActor () -> Root,
        @ViewBuilder destination: @escaping @MainActor (Route) -> Destination
    ) {
        self._path = path
        self.root = root
        self.destination = destination
    }

    var body: some View {
        NavigationView {
            root()
                .background(
                    RouteNavigationLink(
                        path: $path,
                        depth: 0,
                        destination: destination
                    )
                )
        }
        .navigationViewStyle(.stack)
    }
}

@MainActor
private struct RouteNavigationLink<Route: Hashable, Destination: View>: View {
    @Binding var path: [Route]
    let depth: Int
    let destination: @MainActor (Route) -> Destination
    @State private var cachedRoute: Route? = nil

    init(
        path: Binding<[Route]>,
        depth: Int,
        destination: @escaping @MainActor (Route) -> Destination
    ) {
        self._path = path
        self.depth = depth
        self.destination = destination
    }

    private var activeRoute: Route? {
        depth < path.count ? path[depth] : nil
    }

    private var isActive: Binding<Bool> {
        Binding(
            get: { depth < path.count },
            set: { active in
                if !active && depth < path.count {
                    path.removeSubrange(depth...)
                }
            }
        )
    }

    var body: some View {
        NavigationLink(
            destination: LazyNavigationDestination {
                destinationBody()
            },
            isActive: isActive
        ) {
            EmptyView()
        }
        .isDetailLink(false)
        .frame(width: 0, height: 0)
        .hidden()
        .accessibilityHidden(true)
        .onAppear {
            if let route = activeRoute {
                cachedRoute = route
            }
        }
        .onChange(of: activeRoute) { newRoute in
            if let newRoute {
                cachedRoute = newRoute
            }
        }
    }

    private func destinationBody() -> AnyView {
        guard let route = activeRoute ?? cachedRoute else {
            return AnyView(EmptyView())
        }
        return AnyView(
            destination(route)
                .id(route)
                .background(
                    RouteNavigationLink(
                        path: $path,
                        depth: depth + 1,
                        destination: destination
                    )
                )
        )
    }
}

@MainActor
private struct LazyNavigationDestination<Content: View>: View {
    private let build: @MainActor () -> Content

    init(_ build: @escaping @MainActor () -> Content) {
        self.build = build
    }

    var body: some View {
        build()
    }
}

@MainActor
struct AstralModalNavigationView<Content: View>: View {
    private let content: @MainActor () -> Content

    init(@ViewBuilder content: @escaping @MainActor () -> Content) {
        self.content = content
    }

    var body: some View {
        NavigationView {
            content()
        }
        .navigationViewStyle(.stack)
    }
}

extension View {
    @ViewBuilder
    func astralDarkNavigationBar() -> some View {
        if #available(iOS 16.0, *) {
            self.toolbarColorScheme(.dark, for: .navigationBar)
        } else {
            self
        }
    }

    @ViewBuilder
    func astralDarkNavigationBar(background: Color) -> some View {
        if #available(iOS 16.0, *) {
            self
                .toolbarBackground(background, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbarColorScheme(.dark, for: .navigationBar)
        } else {
            self
        }
    }

    @ViewBuilder
    func astralDarkTabBarChrome(background: Color) -> some View {
        if #available(iOS 16.0, *) {
            self
                .toolbarColorScheme(.dark, for: .navigationBar, .tabBar)
                .toolbarBackground(background, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
        } else {
            self
        }
    }

    @ViewBuilder
    func astralMediumLargeSheetPresentation() -> some View {
        if #available(iOS 16.0, *) {
            self
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        } else {
            self
        }
    }

    @ViewBuilder
    func astralHideScrollContentBackground() -> some View {
        if #available(iOS 16.0, *) {
            self.scrollContentBackground(.hidden)
        } else {
            self
        }
    }

    @ViewBuilder
    func astralScrollDismissesKeyboardInteractively() -> some View {
        if #available(iOS 16.0, *) {
            self.scrollDismissesKeyboard(.interactively)
        } else {
            self
        }
    }

    @ViewBuilder
    func astralConditionalAccessibilityAction(
        _ condition: Bool,
        named name: String,
        action: @escaping () -> Void
    ) -> some View {
        if condition {
            self.accessibilityAction(named: Text(name), action)
        } else {
            self
        }
    }
}

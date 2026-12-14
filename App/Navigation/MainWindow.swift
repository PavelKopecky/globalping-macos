import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable {
	case newMeasurement
	case history
	case schedules
	case account

	var id: Self { self }

	var title: String {
		switch self {
			case .newMeasurement: "New Measurement"
			case .history: "History"
			case .schedules: "Schedules"
			case .account: "Account"
		}
	}

	var systemImage: String {
		switch self {
			case .newMeasurement: "plus.circle"
			case .history: "clock.arrow.circlepath"
			case .schedules: "calendar.badge.clock"
			case .account: "person.crop.circle"
		}
	}
}

struct MainWindow: View {
	@SceneStorage("sidebarSelection") private var selection: SidebarItem = .newMeasurement
	@State private var scheduleEditor: ScheduleEditorRequest?
	/// The height below the toolbar, which the schedule editor's sheet hangs in.
	@State private var contentHeight: CGFloat = .infinity
	@State private var isAskingToSignIn = false
	/// The height of the toolbar area: the window buttons' row, none in full screen.
	@State private var topInset: CGFloat = 0
	@State private var areWindowButtonsShown = false
	@Environment(Account.self) private var account
	@Environment(MeasurementSession.self) private var session
	@Environment(MainWindowRouter.self) private var router

	var body: some View {
		// The screens' open run and schedule are observed rather than kept here: a binding to this view's state did
		// not always update the screen in the detail column that changed it.
		@Bindable var router = router

		// The sidebar always shows, so it is a column of its own rather than a split view's, which dragging its edge
		// would collapse: the screens are few, and the page has room beside it.
		HStack(spacing: 0) {
			List(selection: $selection) {
				Section("Measure") {
					row(.newMeasurement)
				}

				Section("Library") {
					row(.history)
					row(.schedules)
				}

				Section {
					row(.account)
				}
			}
			// The logo in the inset above the list arrives on its own.
			.gpOpeningArrival(.sidebar)
			.listStyle(.sidebar)
			.scrollContentBackground(.hidden)
			.safeAreaInset(edge: .top, spacing: 0) {
				SidebarHeader(topInset: topInset, isLogoHidden: areWindowButtonsShown)
					.background {
						WindowButtonsReveal(isShown: $areWindowButtonsShown)
					}
			}
			// The logo shares the page headers' row, under the window buttons, which show while the pointer is over it.
			.ignoresSafeArea(.container, edges: .top)
			.frame(width: 220)
			.background {
				Color.gpSidebar
					.ignoresSafeArea()
			}

			Group {
				switch selection {
					case .newMeasurement:
						NewMeasurementView { id in
							router.openedRecordID = id
							selection = .history
						}
					case .history:
						HistoryView(openedID: $router.openedRecordID) {
							selection = .newMeasurement
						}
					case .account:
						AccountView()
					case .schedules:
						SchedulesView(openedID: $router.openedScheduleID) { request in
							scheduleEditor = request
						} showNewMeasurement: {
							selection = .newMeasurement
						}
				}
			}
			// New Measurement brings in its header, cards and rows one after another; the other screens arrive whole.
			.gpOpeningArrival(selection == .newMeasurement ? nil : .page)
			// "Schedule…" on any result opens the editor with it.
			.environment(\.scheduleRun, ScheduleRunAction { run in
				scheduleEditor = .repeating(run)
			})
			.background {
				Color.gpPage
					.ignoresSafeArea()
			}
			.navigationTitle(selection.title)
		}
		.onGeometryChange(for: CGFloat.self) { geometry in
			geometry.safeAreaInsets.top
		} action: { inset in
			topInset = inset
		}
		.environment(\.isOpeningPending, router.playsOpening)
		.onAppear {
			router.playsOpening = false
		}
		// Routes from the menu bar panel, which may have opened this window just now.
		.onChange(of: router.pending, initial: true) { _, route in
			guard let route else {
				return
			}

			router.pending = nil
			show(route)
		}
		// A credential that stops working fails every request until the user acts, so they are asked once, away from
		// the Account screen, which explains it itself.
		.onChange(of: account.signInRequired) { _, reason in
			isAskingToSignIn = reason != nil && selection != .account
		}
		.onChange(of: account.status) { _, status in
			if status != .signInRequired {
				session.accountChanged()
			}
		}
		// Who is signed in, and their picture, are ready by the time the Account screen shows them.
		.task(id: account.tokens.state) {
			guard account.isSignedIn, account.signInRequired == nil else {
				return
			}

			await account.loadIdentity()
		}
		.task(id: account.avatarURL) {
			await account.loadAvatar()
		}
		.onGeometryChange(for: CGFloat.self) { geometry in
			geometry.size.height
		} action: { height in
			contentHeight = height
		}
		.sheet(item: $scheduleEditor) { request in
			ScheduleEditor(request: request, maximumHeight: contentHeight - Spacing.xLarge) { id in
				router.openedScheduleID = id
				selection = .schedules
			}
		}
		.alert("Sign in to Globalping again", isPresented: $isAskingToSignIn) {
			Button("Open Account") {
				selection = .account
			}

			Button("Not Now", role: .cancel) {}
		} message: {
			if let reason = account.signInRequired {
				Text(AccountView.signInRequiredContent(reason, kind: account.kind).message ?? "")
			}
		}
		// The toolbar holds only the window buttons; pages put their own headers in its row. Hiding it would remove
		// the window buttons too, and with nothing in it macOS shrinks it to a plain title bar, with the buttons in
		// the corner, so it keeps an empty item.
		.toolbar(removing: .title)
		.toolbar {
			if #available(macOS 26.0, *) {
				ToolbarItem(placement: .navigation) {
					ToolbarPlaceholder()
				}
				.sharedBackgroundVisibility(.hidden)
			} else {
				ToolbarItem(placement: .navigation) {
					ToolbarPlaceholder()
				}
			}
		}
	}

	private func show(_ route: MainWindowRoute) {
		switch route {
			case .history(let record):
				router.openedRecordID = record
				selection = .history
			case .account:
				selection = .account
			case .schedule(let id):
				router.openedScheduleID = id
				selection = .schedules
			case .editSchedule(let request):
				scheduleEditor = request
		}
	}

	/// Rows keep their usual colours in every state: the selected row is marked by a neutral wash and a semibold title
	/// rather than the system's accent highlight, which would turn its title and icon white. Every title sets its
	/// weight, as the system list on its own sometimes made rows other than the selected one bold.
	private func row(_ item: SidebarItem) -> some View {
		Label {
			Text(item.title)
				.fontWeight(item == selection ? .semibold : .regular)
				.foregroundStyle(.gpTextPrimary)
		} icon: {
			Image(systemName: item.systemImage)
				.foregroundStyle(.gpBrand)
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(.rect)
		// Clicking History or Schedules shows its list, also from the run or the schedule open on it, which the
		// selection alone would not, as it doesn't change.
		.simultaneousGesture(TapGesture().onEnded {
			showList(of: item)
		})
		.tag(item)
		.sidebarRowBackground(isSelected: item == selection)
	}

	private func showList(of item: SidebarItem) {
		switch item {
			case .history: router.openedRecordID = nil
			case .schedules: router.openedScheduleID = nil
			case .newMeasurement, .account: break
		}
	}
}

#Preview("Main window") {
	let account = Account.inMemory()
	let service = GlobalpingService(account: account)
	let history = MeasurementHistory(container: MeasurementHistory.makeContainer(inMemory: true), client: service.client)

	MainWindow()
		.environment(account)
		.environment(service)
		.environment(history)
		.environment(MeasurementSession(service: service, history: history))
		.environment(MainWindowRouter())
		.environment(ScheduleRunner(history: history, service: service, notifier: ScheduleNotifier()))
		.modelContainer(history.container)
		.frame(width: 1000, height: 640)
}

/// The Globalping logo above the sidebar's sections, in the page headers' row. It gives way to the window buttons
/// while they show over it.
private struct SidebarHeader: View {
	/// The height of the toolbar area above the sidebar.
	let topInset: CGFloat
	let isLogoHidden: Bool

	var body: some View {
		OpeningLogo(height: 22)
			.frame(maxWidth: .infinity, minHeight: PageHeaderMetrics.height, alignment: .leading)
			.padding(.horizontal, Spacing.large)
			.opacity(isLogoHidden ? 0 : 1)
			.gpAnimation(WindowButtonsReveal.fade, value: isLogoHidden)
			.accessibilityLabel("Globalping")
			.padding(.top, PageHeaderMetrics.top(topInset: topInset))
			.padding(.bottom, Spacing.large)
			// Like the toolbar it stands in for, the area moves the window.
			.background {
				Color.clear
					.contentShape(.rect)
					.gesture(WindowDragGesture())
					.allowsWindowActivationEvents(true)
			}
	}
}

/// Keeps the window's toolbar, and with it the window buttons' place, without showing anything.
private struct ToolbarPlaceholder: View {
	var body: some View {
		Color.clear
			.frame(width: 1, height: 1)
			.accessibilityHidden(true)
	}
}

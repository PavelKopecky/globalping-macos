import SwiftUI

/// The form's main action, as on the globalping.io form: Run, a spinner while the measurement is being created, and
/// Stop with the spinner while its results come in. Once a run has probes to offer, a chevron beside it opens
/// "Run on the Same Probes", which runs what the form holds on that run's probes. The two halves keep one width
/// between them, so the fields beside them don't move.
struct RunButton: View {
	enum Phase: Equatable {
		case idle
		/// The measurement is being created: there is nothing to stop yet, so the button takes no clicks.
		case starting
		/// Results are coming in; clicking stops waiting for the rest.
		case running
	}

	let phase: Phase
	/// The width of the whole control.
	let width: CGFloat
	let onRun: () -> Void
	/// Stops the running measurement.
	let onStop: () -> Void
	/// Runs the form on the latest run's probes; `nil` while there is no run to take them from.
	var onRunOnSameProbes: (() -> Void)?

	/// The chevron half, a little narrower than the control is tall.
	private static let menuWidth: CGFloat = 28
	/// The gap between the halves, which shows the card as a divider.
	private static let gap: CGFloat = 1

	@State private var isMenuOpen = false

	var body: some View {
		HStack(spacing: Self.gap) {
			Button(action: phase == .running ? onStop : onRun) {
				Label {
					Text(phase == .running ? "Stop" : "Run")
				} icon: {
					ZStack {
						if phase == .idle {
							Image(systemName: "play.fill")
								.transition(.opacity)
						} else {
							Spinner()
								.transition(.opacity)
						}
					}
					.frame(width: 14, height: 14)
				}
			}
			.gpPrimaryButtonStyle(minWidth: onRunOnSameProbes == nil ? width : width - Self.menuWidth - Self.gap, squaredEdge: onRunOnSameProbes == nil ? nil : .trailing)
			.keyboardShortcut(.return, modifiers: .command)
			.allowsHitTesting(phase != .starting)
			.help(help)
			.accessibilityValue(phase == .starting ? "Starting" : phase == .running ? "Running" : "")

			if let onRunOnSameProbes {
				Button("More Ways to Run", systemImage: "chevron.down") {
					isMenuOpen.toggle()
				}
				.gpPrimaryButtonStyle(minWidth: Self.menuWidth, squaredEdge: .leading, iconOnly: true)
				.gpDropdown(isPresented: $isMenuOpen, edge: .trailing) {
					DropdownMenu(entries: [
						.action("Run on the Same Probes", systemImage: "arrow.triangle.2.circlepath", perform: onRunOnSameProbes),
					])
				}
				.disabled(phase != .idle)
				.help("Run what the form holds on the probes of the latest run")
				.transition(.opacity)
			}
		}
		.gpAnimation(Motion.state, value: phase)
		.gpAnimation(Motion.state, value: onRunOnSameProbes == nil)
	}

	private var help: String {
		switch phase {
			case .idle: "Run the measurement (⌘↩)"
			case .starting: "Starting the measurement…"
			case .running: "Stop waiting for the remaining results (⌘↩)"
		}
	}
}

/// A small ring with a gap in the primary button's label colour, turning once a second; it stands still with Reduce
/// Motion. Unlike a rotating symbol it has no resting angle to snap back to when it goes away. Core Animation turns
/// it on the render server: a SwiftUI timeline would update the window's view graph and lay it out on every frame
/// of a whole measurement.
private struct Spinner: View {
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@Environment(\.self) private var environment

	var body: some View {
		SpinnerRing(color: Color.gpOnPrimary.resolve(in: environment).cgColor, turns: !reduceMotion)
			.padding(1)
			.accessibilityHidden(true)
	}
}

/// The ring as a shape layer, rotated by a repeating Core Animation animation.
private struct SpinnerRing: NSViewRepresentable {
	let color: CGColor
	let turns: Bool

	private static let lineWidth: CGFloat = 1.75
	private static let turnKey = "turn"

	func makeNSView(context: Context) -> RingView {
		RingView()
	}

	func updateNSView(_ view: RingView, context: Context) {
		view.ring.strokeColor = color

		if turns, view.ring.animation(forKey: Self.turnKey) == nil {
			let turn = CABasicAnimation(keyPath: "transform.rotation.z")
			// Clockwise, as the timeline-drawn ring turned.
			turn.fromValue = 0
			turn.toValue = -2 * CGFloat.pi
			turn.duration = 1
			turn.repeatCount = .infinity
			turn.isRemovedOnCompletion = false
			view.ring.add(turn, forKey: Self.turnKey)
		} else if !turns {
			view.ring.removeAnimation(forKey: Self.turnKey)
		}
	}

	final class RingView: NSView {
		let ring = CAShapeLayer()

		override init(frame: NSRect) {
			super.init(frame: frame)
			wantsLayer = true
			ring.fillColor = nil
			ring.lineWidth = SpinnerRing.lineWidth
			ring.lineCap = .round
			ring.strokeEnd = 0.72
			layer?.addSublayer(ring)
		}

		@available(*, unavailable)
		required init?(coder: NSCoder) {
			fatalError("init(coder:) is not supported")
		}

		override var isFlipped: Bool {
			true
		}

		override func layout() {
			super.layout()
			// Without implicit animations, so the ring doesn't slide into its new frame.
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			ring.frame = bounds
			ring.path = CGPath(ellipseIn: bounds.insetBy(dx: SpinnerRing.lineWidth / 2, dy: SpinnerRing.lineWidth / 2), transform: nil)
			CATransaction.commit()
		}
	}
}

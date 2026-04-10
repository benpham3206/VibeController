import AppKit

@MainActor
final class RemoteDiagramViewController: NSViewController {

    var onButtonSelected: ((RemoteButton) -> Void)?

    private let diagramView = SiriRemoteDiagramView()

    override func loadView() {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        diagramView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(diagramView)
        NSLayoutConstraint.activate([
            diagramView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            diagramView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            diagramView.topAnchor.constraint(equalTo: container.topAnchor),
            diagramView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        diagramView.onButtonTapped = { [weak self] button in
            self?.diagramView.setSelectedButton(button)
            self?.onButtonSelected?(button)
        }

        view = container
    }

    func setSelectedButton(_ button: RemoteButton?) {
        diagramView.setSelectedButton(button)
    }

    func setButtonPressed(_ button: RemoteButton, pressed: Bool) {
        diagramView.setButtonPressed(button, pressed: pressed)
    }
}

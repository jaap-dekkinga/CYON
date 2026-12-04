//
//  InterestViewController.swift
//  Podcast
//
//  Created by Gerrit Goossen <developer@gerrit.email> on 1/28/22.
//  Copyright © 2022 TuneURL Inc. All rights reserved.
//

import TuneURL
import UIKit
import WebKit

class InterestViewController: UIViewController {

	// interface
	@IBOutlet weak var actionLabel: UILabel!
	@IBOutlet weak var webView: WKWebView!

	// public
	var userInteracted = false

	// private
	private var tuneURL: TuneURL.Match?

	// CYOA (choose your own adventure)
	private var cyoaOptions = [CYOAOption]()
	private var cyoaCountdown = CYOA.choiceCountdown
	private var cyoaTimer: Timer?
	private var cyoaChoiceMade = false
	private let cyoaContainer = UIView()
	private let cyoaStack = UIStackView()
	private let cyoaCountdownLabel = UILabel()

	// MARK: -

	class func create(with tuneURL: TuneURL.Match, wasUserInitiated: Bool) -> InterestViewController {
		let storyboard = UIStoryboard(name: "TuneURL", bundle: nil)
		let viewController = storyboard.instantiateViewController(withIdentifier: "InterestViewController") as! InterestViewController
		viewController.tuneURL = tuneURL
		return viewController
	}

	// MARK: - UIViewController

	override func viewDidLoad() {
		super.viewDidLoad()
		webView.layer.cornerRadius = 16.0
		webView.layer.masksToBounds = true
		if let tuneURL = self.tuneURL {
			if CYOA.isCYOA(type: tuneURL.type) {
				setupCYOA(tuneURL)
			} else {
				setupTuneURL(tuneURL)
			}
		}
	}

	override func viewWillDisappear(_ animated: Bool) {
		super.viewWillDisappear(animated)
		cyoaTimer?.invalidate()
		cyoaTimer = nil
	}

	// MARK: - Actions

	@IBAction func close(_ sender: AnyObject?) {
		self.dismiss(animated: true, completion: nil)
	}

	@IBAction func openWebsite(_ sender: AnyObject?) {
		performAction()
	}

	// MARK: - Private

	private func performAction() {
		// safety check
		guard let tuneURL = self.tuneURL else {
			return
		}

		switch (tuneURL.type) {

			case "coupon", "open_page", "poll":
				// open the linked page (coupons and polls are hosted web pages)
				open(webURL(from: tuneURL.info))

			case "phone":
				open(contactURL(scheme: "tel", from: tuneURL.info))

			case "sms":
				open(contactURL(scheme: "sms", from: tuneURL.info))

			case "save_page":
				// bookmark this moment of the episode
				Player.shared.bookmark(nil)

			default:
				break
		}

		// close
		self.dismiss(animated: true, completion: nil)
	}

	private func open(_ url: URL?) {
		guard let url else {
			NSLog("[CYON-TURL] no valid url for action \(tuneURL?.type ?? "")")
			return
		}
		UIApplication.shared.open(url, options: [:], completionHandler: nil)
	}

	/// The TuneURL info as a web page url, or nil when it is not one.
	private func webURL(from info: String) -> URL? {
		guard let url = URL(string: info.trimmingCharacters(in: .whitespacesAndNewlines)),
			  let scheme = url.scheme?.lowercased(),
			  (scheme == "http" || scheme == "https") else {
			return nil
		}
		return url
	}

	/// A tel: or sms: url for the phone number in the TuneURL info.
	private func contactURL(scheme: String, from info: String) -> URL? {
		let number = info.filter { $0.isNumber || $0 == "+" }
		guard !number.isEmpty else {
			return nil
		}
		return URL(string: "\(scheme):\(number)")
	}

	private func setupTuneURL(_ tuneURL: TuneURL.Match) {
		// setup the action message
		var actionMessage = ""

		switch (tuneURL.type) {
			case "coupon", "open_page", "poll":
				switch tuneURL.type {
					case "coupon": actionMessage = "Tap to Get Coupon"
					case "poll": actionMessage = "Tap to Vote"
					default: actionMessage = "Tap to Open"
				}
				if let url = webURL(from: tuneURL.info) {
					webView.load(URLRequest(url: url))
				} else {
					webView.isHidden = true
				}

			case "phone":
				actionMessage = "Tap to Call Now"
				webView.isHidden = true

			case "save_page":
				actionMessage = "Tap to Bookmark This Moment"
				if let url = webURL(from: tuneURL.info) {
					webView.load(URLRequest(url: url))
				} else {
					webView.isHidden = true
				}

			case "sms":
				actionMessage = "Tap to Message Now"
				webView.isHidden = true

			default:
				break
		}

		actionLabel.text = actionMessage
	}

	// MARK: - CYOA

	/// Build the choice sheet over the standard interest UI.
	private func setupCYOA(_ tuneURL: TuneURL.Match) {
		// the countdown governs this sheet, not the player's presentation window
		userInteracted = true
		isModalInPresentation = true
		webView.isHidden = true

		cyoaContainer.translatesAutoresizingMaskIntoConstraints = false
		cyoaContainer.backgroundColor = .systemBackground
		view.addSubview(cyoaContainer)
		NSLayoutConstraint.activate([
			cyoaContainer.topAnchor.constraint(equalTo: view.topAnchor),
			cyoaContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
			cyoaContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
			cyoaContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
		])

		let titleLabel = UILabel()
		titleLabel.text = "What happens next?"
		titleLabel.font = .preferredFont(forTextStyle: .title2).withBold()
		titleLabel.textAlignment = .center
		titleLabel.numberOfLines = 0

		let subtitleLabel = UILabel()
		subtitleLabel.text = "Choose your path"
		subtitleLabel.font = .preferredFont(forTextStyle: .subheadline)
		subtitleLabel.textColor = .secondaryLabel
		subtitleLabel.textAlignment = .center

		let spinner = UIActivityIndicatorView(style: .medium)
		spinner.startAnimating()

		cyoaStack.axis = .vertical
		cyoaStack.spacing = 16
		cyoaStack.alignment = .fill
		cyoaStack.addArrangedSubview(spinner)

		cyoaCountdownLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .regular)
		cyoaCountdownLabel.textColor = .secondaryLabel
		cyoaCountdownLabel.textAlignment = .center
		cyoaCountdownLabel.numberOfLines = 0

		let content = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel, cyoaStack, cyoaCountdownLabel])
		content.axis = .vertical
		content.spacing = 12
		content.setCustomSpacing(32, after: subtitleLabel)
		content.setCustomSpacing(32, after: cyoaStack)
		content.translatesAutoresizingMaskIntoConstraints = false
		cyoaContainer.addSubview(content)
		NSLayoutConstraint.activate([
			content.centerYAnchor.constraint(equalTo: cyoaContainer.safeAreaLayoutGuide.centerYAnchor),
			content.leadingAnchor.constraint(equalTo: cyoaContainer.safeAreaLayoutGuide.leadingAnchor, constant: 32),
			content.trailingAnchor.constraint(equalTo: cyoaContainer.safeAreaLayoutGuide.trailingAnchor, constant: -32),
		])

		NSLog("[CYON-CYOA] choice sheet id=\(tuneURL.id) default=\"\(tuneURL.info)\"")

		API.shared.getCYOAOptions(tuneURLID: tuneURL.id) { [weak self] options in
			self?.showCYOAOptions(options)
		}
	}

	private func showCYOAOptions(_ options: [CYOAOption]) {
		guard cyoaChoiceMade == false else { return }

		cyoaOptions = options
		cyoaStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

		if options.isEmpty {
			// nothing registered -- fall back to the trigger's default branch (or keep listening)
			let label = UILabel()
			label.text = (defaultCYOAURL() != nil) ? "Continuing the story…" : "No choices available"
			label.textAlignment = .center
			label.textColor = .secondaryLabel
			cyoaStack.addArrangedSubview(label)
			cyoaCountdown = 3
		} else {
			for (index, option) in options.enumerated() {
				var config = UIButton.Configuration.filled()
				config.title = option.label
				config.baseBackgroundColor = UIColor(named: "Item-Active") ?? .systemBlue
				config.baseForegroundColor = .white
				config.cornerStyle = .medium
				config.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)
				config.titleAlignment = .center
				let button = UIButton(configuration: config)
				button.titleLabel?.numberOfLines = 0
				button.tag = index
				button.addTarget(self, action: #selector(cyoaOptionTapped(_:)), for: .touchUpInside)
				cyoaStack.addArrangedSubview(button)
			}
			cyoaCountdown = CYOA.choiceCountdown
		}

		updateCYOACountdownLabel()
		cyoaTimer?.invalidate()
		cyoaTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
			self?.cyoaTick()
		}
	}

	private func cyoaTick() {
		cyoaCountdown -= 1
		if cyoaCountdown <= 0 {
			cyoaTimer?.invalidate()
			cyoaTimer = nil
			chooseDefaultCYOA()
		} else {
			updateCYOACountdownLabel()
		}
	}

	private func updateCYOACountdownLabel() {
		if cyoaOptions.isEmpty {
			cyoaCountdownLabel.text = nil
		} else {
			cyoaCountdownLabel.text = "The story picks for you in \(cyoaCountdown)s"
		}
	}

	@objc private func cyoaOptionTapped(_ sender: UIButton) {
		guard sender.tag < cyoaOptions.count else { return }
		let option = cyoaOptions[sender.tag]
		NSLog("[CYON-CYOA] chose option[\(sender.tag)] \"\(option.label)\" -> \(option.mp3URL.lastPathComponent)")
		finishCYOA(url: option.mp3URL, title: option.displayTitle)
	}

	/// Countdown ran out: play the trigger's default URL, else the first option.
	private func chooseDefaultCYOA() {
		if let url = defaultCYOAURL() {
			let match = cyoaOptions.first { $0.mp3URL == url }
			NSLog("[CYON-CYOA] timeout -> default \(url.lastPathComponent)")
			finishCYOA(url: url, title: match?.displayTitle)
		} else if let first = cyoaOptions.first {
			NSLog("[CYON-CYOA] timeout -> first option \(first.mp3URL.lastPathComponent)")
			finishCYOA(url: first.mp3URL, title: first.displayTitle)
		} else {
			NSLog("[CYON-CYOA] timeout with no options -- continuing current episode")
			cyoaChoiceMade = true
			dismiss(animated: true)
		}
	}

	private func defaultCYOAURL() -> URL? {
		guard let info = tuneURL?.info.trimmingCharacters(in: .whitespacesAndNewlines),
			  info.lowercased().hasPrefix("https://")
		else {
			return nil
		}
		return URL(string: info)
	}

	private func finishCYOA(url: URL, title: String?) {
		guard cyoaChoiceMade == false else { return }
		cyoaChoiceMade = true
		cyoaTimer?.invalidate()
		cyoaTimer = nil
		dismiss(animated: true) {
			Player.shared.playCYOABranch(url: url, title: title)
		}
	}

}

private extension UIFont {
	func withBold() -> UIFont {
		guard let descriptor = fontDescriptor.withSymbolicTraits(.traitBold) else { return self }
		return UIFont(descriptor: descriptor, size: 0)
	}
}

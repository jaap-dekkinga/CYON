//
//  Player.swift
//  Podcast
//
//  Created on 10/14/21.
//  Copyright © 2021-2022 TuneURL Inc. All rights reserved.
//

import AVKit
import MediaPlayer
import TuneURL
import UIKit

protocol PlayerDelegate {
	func playerMaximize()
	func playerMinimize()
}

let PlayerInsetsChangedNotification = Notification.Name("PlayerInsetsChangedNotification")

class Player: UIViewController {

	enum Reaction {
		case dislike
		case like
		case love
	}

	// static
	static let shared = Player(nibName: "Player", bundle: nil)
	static let miniPlayerHeight = 64.0
	private static var kvoContext = 0

	// constants
	let bookmarkButtonTime = 5.0 // seconds
	let bookmarkRewindTime: Float64 = 10.0 // seconds
	let reactionTime = 3.0 // seconds
	let timeToPresentTuneURL: Float = 10.0 // seconds

	// interface
	@IBOutlet var fullPlayer: UIView!
	@IBOutlet var miniPlayer: UIView!

	// full player
	@IBOutlet weak var authorLabel: UILabel!
	@IBOutlet weak var backButton: UIButton!
	@IBOutlet weak var bookmarkButton: UIButton!
	@IBOutlet weak var currentTime: UILabel!
	@IBOutlet weak var dateLabel: UILabel!
	@IBOutlet weak var dislikeButton: UIButton!
	@IBOutlet weak var dismissButton: UIButton!
	@IBOutlet weak var episodeImage: UIImageView!
	@IBOutlet weak var episodeView: UIView!
	@IBOutlet weak var forwardButton: UIButton!
	@IBOutlet weak var likeButton: UIButton!
	@IBOutlet weak var loveButton: UIButton!
	@IBOutlet weak var playButton: UIButton!
	@IBOutlet weak var reactionContainer: UIView!
	@IBOutlet weak var timeSlider: UISlider!
	@IBOutlet weak var titleLabel: UILabel!
	@IBOutlet weak var totalTime: UILabel!

	// mini player
	@IBOutlet weak var miniAuthorLabel: UILabel!
	@IBOutlet weak var miniEpisodeImage: UIImageView!
	@IBOutlet weak var miniForwardButton: UIButton!
	@IBOutlet weak var miniPlayButton: UIButton!
	@IBOutlet weak var miniTitleLabel: UILabel!

	// public
	var bookmarkTimer: Timer?
	var currentFileURL: URL?
	var currentPlaylistIndex = 0
	var currentStartTime = 0.0
	var delegate: PlayerDelegate!
	var fullPlayerConstraints = [NSLayoutConstraint]()
	var miniPlayerConstraints = [NSLayoutConstraint]()
	var playList = [PlayerItem]()
	var reactionResetTimer: Timer?
	var tuneURLs = [TuneURL.Match]()

	// private
	private var duration: Float64 = 0.0
	private let imageScaleDown: CGFloat = 0.75
	private weak var interestViewController: InterestViewController?
	private var playerItem: PlayerItem?
	private let roundRadius: CGFloat = 5.0
	private var timeSliderIsActive = false

	@objc private dynamic lazy var player = AVPlayer()

	// download indicators over the artwork, shown while an episode downloads
	private let downloadOverlay = DownloadProgressOverlay(compact: false)
	private let miniDownloadOverlay = DownloadProgressOverlay(compact: true)

	// test aid: shows what the TuneURL scan of the current episode found
	private let scanStatusLabel = PaddedLabel()
	#if DEBUG
	private static let showsScanStatus = true
	#else
	private static let showsScanStatus = false
	#endif

	private var activeTuneURL: TuneURL.Match? {
		didSet {
			if ((activeTuneURL?.id ?? -1) != (oldValue?.id ?? -1)) {
				if (activeTuneURL != nil) {
					beginTuneURL()
				} else {
					endTuneURL()
				}
			}
		}
	}

	// MARK: - UIViewController

	override func viewDidLoad() {
		super.viewDidLoad()
		self.view.translatesAutoresizingMaskIntoConstraints = false
		setup()
	}

	override func viewWillAppear(_ animated: Bool) {
		super.viewWillAppear(animated)
		resetBookmarkButton(animated: false)
		resetReactions(animated: false)
	}

	// MARK: - Full Player

	func showFullPlayer() {
		// get the content view from the visual effect view
		guard let contentView = (self.view as? UIVisualEffectView)?.contentView,
			  fullPlayer.superview == nil else {
				  return
			  }

		// add the full player view
		fullPlayer.translatesAutoresizingMaskIntoConstraints = false
		contentView.addSubview(fullPlayer)
		fullPlayerConstraints.append(fullPlayer.leftAnchor.constraint(equalTo: contentView.leftAnchor))
		fullPlayerConstraints.append(fullPlayer.rightAnchor.constraint(equalTo: contentView.rightAnchor))
		fullPlayerConstraints.append(fullPlayer.topAnchor.constraint(equalTo: contentView.topAnchor))
		fullPlayerConstraints.append(fullPlayer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor))

		// activate the constraints
		for constraint in fullPlayerConstraints {
			constraint.isActive = true
		}

		// show the full player view
		fullPlayer.alpha = 1
	}

	func hideFullPlayer() {
		// safety check
		guard fullPlayer.superview != nil else {
			return
		}

		for constraint in fullPlayerConstraints {
			constraint.isActive = false
		}
		fullPlayerConstraints.removeAll()

		fullPlayer.alpha = 0
		fullPlayer.removeFromSuperview()
	}

	// MARK: - Private

	private func resetView() {
		episodeImage.image = UIImage(named: "blankPodcast")
		currentTime.text = "00:00"
		totalTime.text = "--:--"
		timeSlider.setValue(0, animated: false)
	}

	private func setup() {
		fullPlayer.alpha = 0
		miniPlayer.alpha = 0

		setupFullPlayer()
		setupMiniPlayer()
		setupAccessibilityLabels()

		NotificationCenter.default.addObserver(self, selector: #selector(playerStalled), name: NSNotification.Name.AVPlayerItemPlaybackStalled, object: nil)
		setupAudioPlayback()
		let commandCenter = MPRemoteCommandCenter.shared()
		enableCommandCenter(commands: [
			commandCenter.togglePlayPauseCommand: togglePlaying,
			commandCenter.nextTrackCommand: nextTrack,
			commandCenter.previousTrackCommand: previousTrack
		])
	}

	/// Without explicit labels VoiceOver reads the image asset names (e.g. "Player Love Inactive").
	private func setupAccessibilityLabels() {
		backButton.accessibilityLabel = "Back 10 seconds"
		forwardButton.accessibilityLabel = "Forward 10 seconds"
		miniForwardButton.accessibilityLabel = "Forward 10 seconds"
		playButton.accessibilityLabel = "Play or pause"
		miniPlayButton.accessibilityLabel = "Play or pause"
		bookmarkButton.accessibilityLabel = "Bookmark this moment"
		dismissButton.accessibilityLabel = "Minimize player"
		likeButton.accessibilityLabel = "Like"
		dislikeButton.accessibilityLabel = "Dislike"
		loveButton.accessibilityLabel = "Love"
	}

	private func setupFullPlayer() {
		episodeImage.layer.cornerRadius = 12
		downloadOverlay.attach(to: episodeImage)

		// scan status pill under the artwork
		scanStatusLabel.translatesAutoresizingMaskIntoConstraints = false
		scanStatusLabel.font = .preferredFont(forTextStyle: .footnote)
		scanStatusLabel.textColor = .white
		scanStatusLabel.backgroundColor = UIColor.black.withAlphaComponent(0.6)
		scanStatusLabel.textAlignment = .center
		scanStatusLabel.numberOfLines = 2
		scanStatusLabel.layer.cornerRadius = 8
		scanStatusLabel.layer.masksToBounds = true
		scanStatusLabel.isHidden = true
		fullPlayer.addSubview(scanStatusLabel)
		NSLayoutConstraint.activate([
			scanStatusLabel.centerXAnchor.constraint(equalTo: episodeImage.centerXAnchor),
			scanStatusLabel.bottomAnchor.constraint(equalTo: episodeImage.bottomAnchor, constant: -12),
			scanStatusLabel.widthAnchor.constraint(lessThanOrEqualTo: episodeImage.widthAnchor, constant: -24),
		])
		fullPlayer.alpha = 0
		fullPlayer.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(handleMaximizedPan(_:))))
	}

	private func setupAudioPlayback() {
		// setup the audio session
		do {
			try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: .allowAirPlay)
			try AVAudioSession.sharedInstance().setActive(true, options: AVAudioSession.SetActiveOptions.notifyOthersOnDeactivation)
		} catch {
			print("Error setting audio session. (\(error.localizedDescription))")
		}

		// setup the audio player periodic update
		let updateInterval = CMTimeMake(value: 1, timescale: 15)
		player.addPeriodicTimeObserver(forInterval: updateInterval, queue: .main) {
			[weak self] (current) in
			self?.updatePlaybackTime()
		}

		startWatchingPlayerProperties()
	}

	private func enableCommandCenter(commands: [MPRemoteCommand: () -> Void]) {
		UIApplication.shared.beginReceivingRemoteControlEvents()

		commands.forEach { (command, action) in
			command.isEnabled = true
			command.addTarget { (_) -> MPRemoteCommandHandlerStatus in
				action()
				return .success
			}
		}
	}

	private func startPlaying() {
		// safety check
		guard let playerItem = self.playerItem else {
			return
		}

		// get the podcast episode from the cache, showing progress while it downloads
		showDownloadIndicator()
		DownloadCache.shared.cachedFile(for: playerItem, progress: {
			[weak self] fraction in
			guard let self, self.playerItem == playerItem else { return }
			self.downloadOverlay.setProgress(fraction)
			self.miniDownloadOverlay.setProgress(fraction)
		}, completion: {
			[weak self] fileURL in
			// ignore a download that finished after the listener moved on
			guard let self, self.playerItem == playerItem else { return }
			if fileURL == nil {
				NSLog("[CYON] episode download failed: \(playerItem.episode.url ?? "-")")
				self.downloadOverlay.showFailure()
				self.miniDownloadOverlay.showFailure()
			} else {
				self.hideDownloadIndicator()
			}
			self.startPlaying(fileURL)
		})
	}

	private func showScanStatus(_ text: String, hideAfter seconds: Double?) {
		NSLog("[CYON-TURL] scan status: \(text)")
		// test aid only: match percentages are not meant for listeners or App Review
		guard Self.showsScanStatus else { return }
		scanStatusLabel.text = text
		scanStatusLabel.isHidden = false
		scanStatusLabel.alpha = 1
		guard let seconds else { return }
		let shown = text
		DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
			guard let self, self.scanStatusLabel.text == shown else { return }
			UIView.animate(withDuration: 0.3, animations: { self.scanStatusLabel.alpha = 0 }) { _ in
				if self.scanStatusLabel.text == shown { self.scanStatusLabel.isHidden = true }
			}
		}
	}

	private func reportScanResult(_ matches: [TuneURL.Match]) {
		let choices = matches.filter { CYOA.isCYOA(type: $0.type) }
		if let first = choices.first {
			let at = Float64(first.time).formatDuration()
			let more = choices.count > 1 ? " (+\(choices.count - 1) more)" : ""
			showScanStatus("Choice moment at \(at), match \(first.matchPercentage)%\(more)", hideAfter: 8)
		} else if matches.isEmpty {
			showScanStatus("No choice moments found in this episode", hideAfter: 8)
		} else {
			let best = matches.max { $0.matchPercentage < $1.matchPercentage }!
			showScanStatus("No choice moment matched (best: \(best.type) \(best.matchPercentage)%)", hideAfter: 8)
		}
	}

	private func showDownloadIndicator() {
		downloadOverlay.show()
		miniDownloadOverlay.show()
	}

	private func hideDownloadIndicator() {
		downloadOverlay.hide()
		miniDownloadOverlay.hide()
	}

	private func startPlaying(_ fileURL: URL?) {
		// safety check
		guard let fileURL = fileURL else {
			return
		}

		// reset playback
		tuneURLs.removeAll()

		// set the current item
		let item = AVPlayerItem(url: fileURL)
		player.replaceCurrentItem(with: item)
		currentFileURL = fileURL

		// skip to the start time
		if (currentStartTime != 0.0) {
			player.seek(to: CMTime(seconds: currentStartTime, preferredTimescale: Int32(NSEC_PER_SEC)))
		}

		// start playback
		player.play()

		// update the now playing info
		updateNowPlayingInfo()

		// process the podcast for tuneurls
		let scanStart = CFAbsoluteTimeGetCurrent()
		NSLog("[CYON-TURL] processAudio START file=\(fileURL.lastPathComponent)")
		showScanStatus("Looking for choice moments…", hideAfter: nil)
		
		Detector.processAudio(for: fileURL) { [weak self] matches in
		    let elapsed = CFAbsoluteTimeGetCurrent() - scanStart
		    guard let self = self else {
		        NSLog("[CYON-TURL] processAudio DONE self deallocated elapsed=\(String(format: "%.2fs", elapsed))")
		        return
		    }
		
		    let urlChanged = (self.currentFileURL != fileURL)
		    NSLog("[CYON-TURL] processAudio DONE matches=\(matches.count) elapsed=\(String(format: "%.2fs", elapsed)) urlChanged=\(urlChanged)")
		
		    // log each match up front, before the URL-change guard drops them
		    for (i, m) in matches.enumerated() {
		        NSLog("[CYON-TURL]   match[\(i)] id=\(m.id) time=\(m.time)s matchPct=\(m.matchPercentage) name=\"\(m.name)\" type=\"\(m.type)\"")
		    }
		
		    if !urlChanged {
		        DispatchQueue.main.async { self.reportScanResult(matches) }
		    }

		    if (matches.count > 0), !urlChanged {
		        DispatchQueue.main.async {
		            self.tuneURLs = matches
		            NSLog("[CYON-TURL] tuneURLs saved count=\(matches.count)")
		        }
		    } else if urlChanged {
		        NSLog("[CYON-TURL] DISCARDED — episode changed during scan")
		    }
		}
	}

	private func enlargeImage() {
		UIView.animate(withDuration: 0.75, delay: 0, usingSpringWithDamping: 0.5, initialSpringVelocity: 1, options: .curveEaseOut, animations: {
			[unowned self] in
			self.episodeView.transform = .identity
		})
	}

	private func contractImage() {
		UIView.animate(withDuration: 0.75, delay: 0, usingSpringWithDamping: 0.5, initialSpringVelocity: 1, options: .curveEaseOut, animations: {
			[unowned self] in
			self.episodeView.transform = CGAffineTransform(scaleX: self.imageScaleDown, y: self.imageScaleDown)
		})
	}

	@IBAction func minimizePlayer(_ sender: AnyObject?) {
		delegate.playerMinimize()
	}

	@IBAction func togglePlaying() {
		if (player.timeControlStatus == .paused) {
			player.play()
		} else {
			player.pause()
		}
	}

	@objc private func handleMaximizedPan(_ gesture: UIPanGestureRecognizer) {
		if gesture.state == .changed {
			let translation = gesture.translation(in: self.view.superview)
			if translation.y < 0 { return }
			self.view.transform = CGAffineTransform(translationX: 0, y: translation.y)
//			self.fullPlayer.alpha = 1 + translation.y / 200
//			self.miniPlayer.alpha = -translation.y / 200
		} else if gesture.state == .ended {
			let translation = gesture.translation(in: self.view.superview)
			let velocity = gesture.velocity(in: self.view.superview)
			if translation.y > 200 || (velocity.y > 500 && translation.y < 200) {
				self.view.transform = .identity
				minimizePlayer(nil)
				return
			}

			UIView.animate(withDuration: 0.5, delay: 0, usingSpringWithDamping: 0.7, initialSpringVelocity: 1, options: .curveEaseOut, animations: {
				self.view.transform = .identity
//				self.miniPlayer.alpha = 0
//				self.fullPlayer.alpha = 1
			})
		}
	}

	// MARK: - Actions

	@IBAction func rewind(_ sender: AnyObject?) {
		seekTo(delta: -10)
	}

	@IBAction func bookmark(_ sender: AnyObject?) {
		// safety check
		guard let playerItem = self.playerItem,
			  (bookmarkTimer == nil) else {
			return
		}

		// add the bookmark
		var time = (player.currentTime().seconds - bookmarkRewindTime)
		time = max(time, 0.0)
		Bookmarks.shared.addBookmark(playerItem: playerItem, time: time)

		// report the bookmark was created
		Reporting.shared.report(playerItem: playerItem, action: .bookmarked, time: time)

		// update the bookmark button
		bookmarkButton.isUserInteractionEnabled = false
		bookmarkButton.tintColor = UIColor(named: "Button-Bookmark")

		// start the bookmark reset timer
		bookmarkTimer = Timer.scheduledTimer(withTimeInterval: bookmarkButtonTime, repeats: false) {
			[weak self] _ in
			self?.resetBookmarkButton(animated: true)
		}
	}

	@IBAction func dislike(_ sender: AnyObject?) {
		reaction(.dislike)
	}

	@IBAction func fastForward(_ sender: AnyObject?) {
		seekTo(delta: 10)
	}

	@IBAction func like(_ sender: AnyObject?) {
		reaction(.like)
	}

	@IBAction func love(_ sender: AnyObject?) {
		reaction(.love)
	}

	@IBAction func timeSliderChanged(_ sender: AnyObject?) {
		// update the displayed playback time
		let newProgress = timeSlider.value
		let newSeconds = (Float64(newProgress) * duration)
		currentTime.text = newSeconds.formatDuration()
	}

	@IBAction func timeSliderTouchBegan(_ sender: AnyObject?) {
		timeSliderIsActive = true
	}

	@IBAction func timeSliderTouchEnded(_ sender: AnyObject?) {
		// update the playback time
		let newProgress = timeSlider.value
		let newSeconds = (Float64(newProgress) * duration)
		currentTime.text = newSeconds.formatDuration()
		let newTime = CMTime(seconds: newSeconds, preferredTimescale: Int32(NSEC_PER_SEC))
		player.seek(to: newTime)
		timeSliderIsActive = false
	}

	// MARK: - Public

	var additionalContentInsets: UIEdgeInsets {
		var insets = UIEdgeInsets.zero
		if (miniPlayer.superview != nil) {
			insets.bottom = Player.miniPlayerHeight
		}
		return insets
	}

	@objc func maximizePlayer() {
		delegate.playerMaximize()
	}

	func setPlayerItem(_ newPlayerItem: PlayerItem, startTime: Double = 0.0) {
		// check for a new player item
		if (playerItem == newPlayerItem) {
			// same item -- skip to the time and resume, like selecting any other item
			currentStartTime = startTime
			player.seek(to: CMTime(seconds: currentStartTime, preferredTimescale: Int32(NSEC_PER_SEC)))
			player.play()
			return
		}

		// reset
		resetView()
		player.pause()

		// save the player item
		playerItem = newPlayerItem
		currentStartTime = startTime

		// update the item details
		titleLabel.text = newPlayerItem.displayTitle
		authorLabel.text = newPlayerItem.displayAuthor
		dateLabel.text = newPlayerItem.episode.date
		miniTitleLabel.text = newPlayerItem.displayTitle
		miniAuthorLabel.text = newPlayerItem.displayAuthor

		// update the episode artwork
		if let episodeImageURL = newPlayerItem.displayArtwork {
			miniEpisodeImage.downloadImage(url: episodeImageURL)
			episodeImage.downloadImage(url: episodeImageURL)
		} else {
			miniEpisodeImage.image = UIImage(named: "blankPodcast")
			episodeImage.image = UIImage(named: "blankPodcast")
		}

		// reset the episode view animation
		episodeView.transform = CGAffineTransform(scaleX: imageScaleDown, y: imageScaleDown)

		// report the starting playback on a new item
		Reporting.shared.report(playerItem: newPlayerItem, action: .started, time: startTime)

		// start playing
		startPlaying()
	}

	// MARK: - Private

	func notifyContentInsetsShouldChange() {
		NotificationCenter.default.post(name: PlayerInsetsChangedNotification, object: nil)
	}

	@objc private func playerStalled() {
		// TODO: handle player stalls
	}

	private func resetBookmarkButton(animated: Bool) {
		// reset the bookmark button color
		if (animated) {
			UIView.animate(withDuration: 0.333) {
				self.bookmarkButton.tintColor = UIColor(named: "Button-Disabled")
			}
		} else {
			// reset without animation
			bookmarkButton.tintColor = UIColor(named: "Button-Disabled")
		}
		bookmarkButton.isUserInteractionEnabled = true
		// remove any bookmark button timer
		bookmarkTimer?.invalidate()
		bookmarkTimer = nil
	}

	private func seekTo(delta: Int64) {
		let seconds = CMTimeMake(value: delta, timescale: 1)
		let seekTime = CMTimeAdd(player.currentTime(), seconds)
		player.seek(to: seekTime)
	}

	private func updateNowPlayingInfo() {
		// safety check
		guard let playerItem = self.playerItem else {
			MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
			return
		}

		// create the now playing info
		var info = [String : Any]()

//		info[MPNowPlayingInfoCollectionIdentifier]
//		info[MPNowPlayingInfoPropertyAvailableLanguageOptions]
//		info[MPNowPlayingInfoPropertyAssetURL]
		info[MPNowPlayingInfoPropertyChapterCount] = NSNumber(value: 1)
		info[MPNowPlayingInfoPropertyChapterNumber] = NSNumber(value: 0)
//		info[MPNowPlayingInfoPropertyCurrentLanguageOptions]
//		info[MPNowPlayingInfoPropertyDefaultPlaybackRate]
//		info[MPNowPlayingInfoPropertyCurrentPlaybackDate]
//		info[MPNowPlayingInfoPropertyElapsedPlaybackTime]
//		info[MPNowPlayingInfoPropertyExternalContentIdentifier]
//		info[MPNowPlayingInfoPropertyExternalUserProfileIdentifier]
		info[MPNowPlayingInfoPropertyIsLiveStream] = NSNumber(value: 0)
		info[MPNowPlayingInfoPropertyMediaType] = NSNumber(value: MPNowPlayingInfoMediaType.audio.rawValue)
//		info[MPNowPlayingInfoPropertyPlaybackProgress]
		info[MPNowPlayingInfoPropertyPlaybackQueueCount] = NSNumber(value: playList.count)
		info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = NSNumber(value: currentPlaylistIndex)
		info[MPNowPlayingInfoPropertyPlaybackRate] = NSNumber(value: 1.0)
//		info[MPNowPlayingInfoPropertyServiceIdentifier]

		info[MPMediaItemPropertyTitle] = playerItem.displayTitle
		info[MPMediaItemPropertyArtist] = playerItem.displayAuthor
		info[MPMediaItemPropertyAlbumArtist] = playerItem.displayAuthor
		info[MPMediaItemPropertyPlaybackDuration] = NSNumber(value: self.duration)

		// create the temporary artwork
		if let genericArtwork = UIImage(named: "blankPodcast") {
			let temporaryArtwork = MPMediaItemArtwork(boundsSize: genericArtwork.size) {
				_ in
				return genericArtwork
			}
			info[MPMediaItemPropertyArtwork] = temporaryArtwork
		}

		MPNowPlayingInfoCenter.default().nowPlayingInfo = info

		// TODO: don't reload the image every time

		// load the podcast image
		let tempIv = UIImageView()
		tempIv.downloadImage(url: playerItem.displayArtwork ?? "") { (image) in
			if let image = image {
				let artwork = MPMediaItemArtwork(boundsSize: image.size, requestHandler: { (_) -> UIImage in
					return image
				})
				MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] = artwork
			}
		}
	}

	private func updatePlaybackTime() {
		// safety check
		guard (player.currentItem?.status == .readyToPlay) else {
			return
		}

		let seconds = player.currentTime().seconds

		// update now playing info
		MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyElapsedPlaybackTime] = NSNumber(value: seconds)

		if (timeSliderIsActive == false) {
			// update the player interface
			currentTime.text = seconds.formatDuration()
			updateTimeSlider(current: seconds)

			// update any active tuneurl
			let currentTime = Float(seconds)
			var currentTuneURL: TuneURL.Match?
			for tuneURL in self.tuneURLs {
				if (currentTime >= tuneURL.time) && (currentTime < (tuneURL.time + self.timeToPresentTuneURL)) {
					currentTuneURL = tuneURL
					break
				}
			}
			activeTuneURL = currentTuneURL
		}
	}

	private func updateTimeSlider(current: Float64) {
		let ratio = Float(current / duration)
		timeSlider.setValue(ratio, animated: true)
	}

	// MARK: - NSObject

	func startWatchingPlayerProperties() {
		// watch player properties
		addObserver(self, forKeyPath: "player.currentItem.duration", options: [.new, .initial], context: &Player.kvoContext)
		addObserver(self, forKeyPath: "player.rate", options: [.new, .initial], context: &Player.kvoContext)
		addObserver(self, forKeyPath: "player.currentItem.status", options: [.new, .initial], context: &Player.kvoContext)
	}

	private func stopWatchingPlayerProperties() {
		// stop watching player properties
		removeObserver(self, forKeyPath: "player.currentItem.duration", context: &Player.kvoContext)
		removeObserver(self, forKeyPath: "player.rate", context: &Player.kvoContext)
		removeObserver(self, forKeyPath: "player.currentItem.status", context: &Player.kvoContext)
	}

	override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey : Any]?, context: UnsafeMutableRawPointer?) {
		// safefy check
		guard (context == &Player.kvoContext) else {
			super.observeValue(forKeyPath: keyPath, of: object, change: change, context: context)
			return
		}

		if (keyPath == "player.currentItem.duration") {
			// player item duration changed
			if let cmTime = player.currentItem?.duration,
			   (cmTime.isIndefinite == false) {
				duration = cmTime.seconds
				totalTime.text = duration.formatDuration()
				MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyPlaybackDuration] = duration
			} else {
				totalTime.text = "--:--"
			}
		} else if (keyPath == "player.rate") {
			// player rate changed
			if (player.rate == 0.0) {
				// paused
				miniPlayButton.setImage(UIImage(named: "Mini-Player-Play"), for: .normal)
				playButton.setImage(UIImage(named: "Player-Play"), for: .normal)
				contractImage()
			} else {
				// playing
				miniPlayButton.setImage(UIImage(named: "Mini-Player-Pause"), for: .normal)
				playButton.setImage(UIImage(named: "Player-Pause"), for: .normal)
				enlargeImage()
			}
		} else if (keyPath == "player.currentItem.status") {
			// player item status changed
//			if (newStatus == .readyToPlay) {
//			} else if (newStatus == .failed) {
//			}
		}
	}

	// MARK: - Mini Player

	func showMiniPlayer(above tabBarTop: NSLayoutYAxisAnchor) {
		// get the content view from the visual effect view
		guard let contentView = (self.view as? UIVisualEffectView)?.contentView,
			  miniPlayer.superview == nil else {
			return
		}

		// add the mini player view
		miniPlayer.translatesAutoresizingMaskIntoConstraints = false
		contentView.addSubview(miniPlayer)
		miniPlayerConstraints.append(miniPlayer.leftAnchor.constraint(equalTo: contentView.leftAnchor))
		miniPlayerConstraints.append(miniPlayer.rightAnchor.constraint(equalTo: contentView.rightAnchor))
		miniPlayerConstraints.append(miniPlayer.topAnchor.constraint(equalTo: contentView.topAnchor))
		miniPlayerConstraints.append(miniPlayer.bottomAnchor.constraint(equalTo: tabBarTop))

		// activate the constraints
		for constraint in miniPlayerConstraints {
			constraint.isActive = true
		}

		// show the mini player
		miniPlayer.alpha = 1
	}

	func hideMiniPlayer() {
		// safety check
		guard miniPlayer.superview != nil else {
			return
		}

		for constraint in miniPlayerConstraints {
			constraint.isActive = false
		}
		miniPlayerConstraints.removeAll()

		miniPlayer.alpha = 0
		miniPlayer.removeFromSuperview()
		notifyContentInsetsShouldChange()
	}

	// MARK: -

	private func setupMiniPlayer() {
		miniEpisodeImage.layer.cornerRadius = 8
		miniDownloadOverlay.attach(to: miniEpisodeImage)

		// add the gesture recognizers
		miniPlayer.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(maximizePlayer)))
		miniPlayer.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(handleMinimizedPan(_:))))
	}

	@objc private func handleMinimizedPan(_ gesture: UIPanGestureRecognizer) {
		if gesture.state == .ended {
			let velocity = gesture.velocity(in: self.view.superview)
			if velocity.y < -500 {
				maximizePlayer()
				return
			}
		}
	}

	private func nextTrack() {
		// get the next player item
		currentPlaylistIndex += 1
		if currentPlaylistIndex >= playList.count {
			currentPlaylistIndex = 0
		}
		// set the new player item
		setPlayerItem(playList[currentPlaylistIndex])
	}

	private func previousTrack() {
		// get the previous player item
		currentPlaylistIndex -= 1
		if currentPlaylistIndex < 0 {
			currentPlaylistIndex = playList.count - 1
		}
		// set the new player item
		setPlayerItem(playList[currentPlaylistIndex])
	}

	// MARK: - Reactions

	private func reaction(_ type: Reaction) {
		// safety check
		guard let playerItem = self.playerItem,
			  (reactionResetTimer == nil) else {
			return
		}

		var action: Reporting.Action
		let time = player.currentTime().seconds

		// update the reaction buttons
		switch type {
			case .dislike:
				dislikeButton.setImage(UIImage(named: "Player-Dislike-Active"), for: .normal)
				dislikeButton.tintColor = UIColor(named: "Item-Active")
				action = .disliked
			case .like:
				likeButton.setImage(UIImage(named: "Player-Like-Active"), for: .normal)
				likeButton.tintColor = UIColor(named: "Item-Active")
				action = .liked
			case .love:
				loveButton.setImage(UIImage(named: "Player-Love-Active"), for: .normal)
				loveButton.tintColor = UIColor(named: "Item-Favorite")
				action = .loved
		}

		// disable the buttons
		dislikeButton.isUserInteractionEnabled = false
		likeButton.isUserInteractionEnabled = false
		loveButton.isUserInteractionEnabled = false

		// report the reaction
		Reporting.shared.report(playerItem: playerItem, action: action, time: time)

		// start the reaction reset timer
		reactionResetTimer = Timer.scheduledTimer(withTimeInterval: reactionTime, repeats: false) {
			[weak self] _ in
			self?.resetReactions(animated: true)
		}
	}

	private func resetReactions(animated: Bool) {
		// clear the reaction timer
		reactionResetTimer?.invalidate()
		reactionResetTimer = nil
		// reset the reaction buttons
		dislikeButton.isUserInteractionEnabled = true
		likeButton.isUserInteractionEnabled = true
		loveButton.isUserInteractionEnabled = true
		if (animated) {
			// reset with animation
			UIView.transition(with: reactionContainer, duration: 0.333, options: [.curveEaseOut, .transitionCrossDissolve], animations: {
				self.dislikeButton.setImage(UIImage(named: "Player-Dislike-Inactive"), for: .normal)
				self.dislikeButton.tintColor = UIColor(named: "Button-Disabled")
				self.likeButton.setImage(UIImage(named: "Player-Like-Inactive"), for: .normal)
				self.likeButton.tintColor = UIColor(named: "Button-Disabled")
				self.loveButton.setImage(UIImage(named: "Player-Love-Inactive"), for: .normal)
				self.loveButton.tintColor = UIColor(named: "Button-Disabled")
			}, completion: nil)
		} else {
			// reset without animation
			dislikeButton.setImage(UIImage(named: "Player-Dislike-Inactive"), for: .normal)
			dislikeButton.tintColor = UIColor(named: "Button-Disabled")
			likeButton.setImage(UIImage(named: "Player-Like-Inactive"), for: .normal)
			likeButton.tintColor = UIColor(named: "Button-Disabled")
			loveButton.setImage(UIImage(named: "Player-Love-Inactive"), for: .normal)
			loveButton.tintColor = UIColor(named: "Button-Disabled")
		}
	}

	// MARK: - TuneURL support

	private func beginTuneURL() {
	    guard let tuneURL = activeTuneURL, interestViewController == nil else {
	        return
	    }
	
	    NSLog("[CYON-TURL] WINDOW OPEN id=\(tuneURL.id) time=\(tuneURL.time)s matchPct=\(tuneURL.matchPercentage) name=\"\(tuneURL.name)\" type=\"\(tuneURL.type)\"")
	
	    let viewController = InterestViewController.create(with: tuneURL, wasUserInitiated: false)
	    UIApplication.shared.currentKeyWindow?.rootViewController?.present(viewController, animated: true)
	    interestViewController = viewController
	}
	
	private func endTuneURL() {
	    guard let viewController = interestViewController else {
	        return
	    }
	
	    NSLog("[CYON-TURL] WINDOW CLOSE userInteracted=\(viewController.userInteracted)")
	
	    if viewController.userInteracted == false {
	        interestViewController?.dismiss(animated: true, completion: nil)
	        interestViewController = nil
	    }
	}

	// MARK: - CYOA support

	/// Switch playback to the branch the listener chose (or the default on timeout).
	///
	/// Builds a new PlayerItem for the branch on the current podcast so the
	/// normal download/cache path, labels, reporting, and TuneURL scanning all
	/// apply -- the new file is scanned for its own choice moment, which is what
	/// chains the story forward.
	func playCYOABranch(url: URL, title: String?) {
		NSLog("[CYON-CYOA] playing branch \(url.lastPathComponent)")

		let podcast = playerItem?.podcast ?? Podcast(json: ["trackName": "Choose Your Own Adventure"])
		var episode = playerItem?.episode ?? Episode(data: ["published_at": ""])
		episode.url = url.absoluteString
		episode.title = title ?? url.deletingPathExtension().lastPathComponent

		// clear the finished choice so it can't re-trigger while the next file loads
		tuneURLs.removeAll()
		activeTuneURL = nil

		setPlayerItem(PlayerItem(episode: episode, podcast: podcast))
	}

	// Testing purpose
	/// Debug helper: play a local file directly (no download, no PlayerItem).
	/// Skips DownloadCache since the file is already on disk.
	public static func debugPlayFile(_ fileURL: URL, title: String = "Debug") {
	    NSLog("[CYON-TURL] debugPlayFile \(fileURL.lastPathComponent)")
	    Player.shared.debugPlayLocal(fileURL: fileURL)
	    Player.shared.maximizePlayer()
	}
	
	/// Instance-side worker for debugPlayFile — needs to be here to reach `startPlaying`.
	private func debugPlayLocal(fileURL: URL) {
	    // Update the visible player labels a bit so the user knows what's on
	    self.titleLabel?.text = fileURL.deletingPathExtension().lastPathComponent
	    self.miniTitleLabel?.text = fileURL.deletingPathExtension().lastPathComponent
	    self.authorLabel?.text = "Debug"
	    self.miniAuthorLabel?.text = "Debug"
	
	    // Reuse the private startPlaying — same file path AVPlayer + Detector.processAudio run.
	    self.currentStartTime = 0.0
	    self.startPlaying(fileURL)
	}
}

/// UILabel with text insets, used for the scan status pill.
final class PaddedLabel: UILabel {
	var insets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)

	override func drawText(in rect: CGRect) {
		super.drawText(in: rect.inset(by: insets))
	}

	override var intrinsicContentSize: CGSize {
		let size = super.intrinsicContentSize
		return CGSize(width: size.width + insets.left + insets.right, height: size.height + insets.top + insets.bottom)
	}
}

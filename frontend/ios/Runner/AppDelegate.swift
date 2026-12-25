import UIKit
import AVFoundation
import Flutter
import GoogleMaps
import FirebaseCore
import FirebaseMessaging

@main
@objc class AppDelegate: FlutterAppDelegate, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
  // Register legacy notification plugins before UIApplication finishes launching.
  lazy var appFlutterEngine = FlutterEngine(name: "whizz.application")

  private var fcmMethodChannel: FlutterMethodChannel?
  private var statementExportChannel: FlutterMethodChannel?
  private var statementExportResult: FlutterResult?
  private var statementExportDirectory: URL?
  private var mapsChannel: FlutterMethodChannel?
  private var mapsReady = false


  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    let assetPath = FlutterDartProject.lookupKey(forAsset: ".env")
    let envURL = Bundle.main.bundleURL.appendingPathComponent(assetPath)
    let env = try? String(contentsOf: envURL, encoding: .utf8)
    let mapsKey = env?.components(separatedBy: .newlines).lazy.compactMap { line -> String? in
      let parts = line.split(separator: "=", maxSplits: 1)
      guard parts.count == 2,
            parts[0].trimmingCharacters(in: .whitespaces) == "GOOGLE_MAPS_API_KEY"
      else { return nil }
      return parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"' ").union(.whitespaces))
    }.first
    if let mapsKey = mapsKey, !mapsKey.isEmpty {
      mapsReady = GMSServices.provideAPIKey(mapsKey)
    } else {
      mapsReady = false
    }
    // Register for remote notifications
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self
      let authOptions: UNAuthorizationOptions = [.alert, .badge, .sound]
      UNUserNotificationCenter.current().requestAuthorization(
        options: authOptions,
        completionHandler: { granted, _ in
          print("🔔 Notification permission granted: \(granted)")
        }
      )
    } else {
      let settings: UIUserNotificationSettings =
        UIUserNotificationSettings(types: [.alert, .badge, .sound], categories: nil)
      application.registerUserNotificationSettings(settings)
    }

    // Register for remote notifications
    application.registerForRemoteNotifications()

    // Set FCM messaging delegate
    // FlutterFire owns the messaging delegate and forwards token refresh events.

    // Explicitly request FCM token on startup (after APNs token is available)
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
      Messaging.messaging().token { token, error in
        if let error = error {
          print("❌ Error fetching FCM token on startup: \(error)")
        } else if let token = token {
          print("✅ FCM Token fetched on startup: \(token)")
        } else {
          print("⚠️ FCM Token is nil on startup - APNs might not be registered yet")
        }
      }
    }

    appFlutterEngine.run()
    configureFlutterEngine()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func configureFlutterEngine() {
    // Register plugins (Firebase will be auto-configured by plugin)
    GeneratedPluginRegistrant.register(with: appFlutterEngine)
    if let soundRegistrar = appFlutterEngine.registrar(forPlugin: "NotificationSoundFiles") { NotificationSoundFiles.register(with: soundRegistrar) }
    mapsChannel = FlutterMethodChannel(
      name: "com.whizz.merchants/maps",
      binaryMessenger: appFlutterEngine.binaryMessenger
    )
    mapsChannel?.setMethodCallHandler { [weak self] call, result in
      if call.method == "isConfigured" {
        result(self?.mapsReady ?? false)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    print("✅ Flutter plugins registered")
    
    // Set up Flutter Method Channel for FCM communication
    // Configure channels after the Flutter engine has initialized.
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.configureStatementExport(appFlutterEngine.binaryMessenger)
      self.fcmMethodChannel = FlutterMethodChannel(
        name: "com.wiz.wizmerchantapp/fcm",
        binaryMessenger: appFlutterEngine.binaryMessenger
      )
      print("✅ FlutterMethodChannel set up: com.wiz.wizmerchantapp/fcm")

      // Force token fetch after channel setup
      print("🔥 Requesting FCM token immediately after channel setup...")
      Messaging.messaging().token { token, error in
        if let error = error {
          print("❌ Error fetching FCM token on startup: \(error)")
        } else if let token = token {
          self.fcmMethodChannel?.invokeMethod("onTokenRefresh", arguments: token)
        } else {
          print("⚠️ FCM Token is nil on startup")
        }
      }

      self.fcmMethodChannel?.setMethodCallHandler { [weak self] (call, result) in
        switch call.method {
        case "getFCMToken":
          Messaging.messaging().token { token, error in
            if let error = error {
              print("❌ Error fetching FCM token: \(error)")
              result(
                FlutterError(code: "TOKEN_ERROR", message: error.localizedDescription, details: nil)
              )
            } else if let token = token {
              print("📱 FCM Token retrieved: \(token)")
              result(token)
            } else {
              result(FlutterError(code: "TOKEN_NULL", message: "Token is null", details: nil))
            }
          }
        case "requestNotificationPermissions":
          self?.requestNotificationPermissions(result: result)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }

  }

  private var flutterViewController: FlutterViewController? {
    UIApplication.shared.connectedScenes.compactMap {
      ($0.delegate as? FlutterSceneDelegate)?.window?.rootViewController as? FlutterViewController
    }.first
  }

  private var statementExportsRoot: URL {
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("MerchantStatementExports", isDirectory: true)
  }

  private func configureStatementExport(_ messenger: FlutterBinaryMessenger) {
    // Remove remnants from a previous process before opening any new export.
    try? FileManager.default.removeItem(at: statementExportsRoot)
    statementExportChannel = FlutterMethodChannel(
      name: "com.wiz.wizmerchantapp/statement-export", binaryMessenger: messenger)
    statementExportChannel?.setMethodCallHandler { [weak self] call, result in
      guard call.method == "saveCsv" else { result(FlutterMethodNotImplemented); return }
      guard let self = self else { result(FlutterError(code: "EXPORT_UNAVAILABLE", message: nil, details: nil)); return }
      guard self.statementExportResult == nil else { result(FlutterError(code: "EXPORT_BUSY", message: nil, details: nil)); return }
      guard UIApplication.shared.applicationState == .active,
        let controller = self.flutterViewController,
        controller.presentedViewController == nil,
        let args = call.arguments as? [String: Any],
        let filename = args["filename"] as? String,
        filename.rangeOfCharacter(from: .newlines) == nil,
        filename.range(of: #"^branch-(statement|sales-report)-\d{4}-\d{2}-\d{2}-\d{4}-\d{2}-\d{2}\.csv$"#, options: .regularExpression) != nil,
        let typedBytes = args["bytes"] as? FlutterStandardTypedData,
        case let bytes = typedBytes.data,
        !bytes.isEmpty, bytes.count <= 2 * 1024 * 1024
      else { result(FlutterError(code: "INVALID_EXPORT", message: nil, details: nil)); return }
      let directory = self.statementExportsRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
      do {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
          attributes: [.protectionKey: FileProtectionType.complete])
        var privateDirectory = directory
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try privateDirectory.setResourceValues(values)
        let file = directory.appendingPathComponent(filename)
        try bytes.write(to: file, options: [.atomic, .completeFileProtection])
        let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
        picker.delegate = self
        self.statementExportDirectory = directory
        self.statementExportResult = result
        controller.present(picker, animated: true)
        picker.presentationController?.delegate = self
      } catch {
        try? FileManager.default.removeItem(at: directory)
        result(FlutterError(code: "EXPORT_FAILED", message: "تعذر حفظ الكشف", details: nil))
      }
    }
  }

  private func finishStatementExport(_ saved: Bool) {
    let completion = statementExportResult
    statementExportResult = nil
    if let directory = statementExportDirectory { try? FileManager.default.removeItem(at: directory) }
    statementExportDirectory = nil
    completion?(saved)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    finishStatementExport(!urls.isEmpty)
  }
  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finishStatementExport(false) }
  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    if presentationController.presentedViewController is UIDocumentPickerViewController { finishStatementExport(false) }
  }

  // Request notification permissions
  private func requestNotificationPermissions(result: @escaping FlutterResult) {
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().requestAuthorization(
        options: [.alert, .badge, .sound]
      ) { granted, error in
        if let error = error {
          result(
            FlutterError(
              code: "PERMISSION_ERROR", message: error.localizedDescription, details: nil))
        } else {
          result(granted)
        }
      }
    } else {
      result(true)
    }
  }

  // Handle FCM token refresh
  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
    Messaging.messaging().apnsToken = deviceToken

    // After setting APNs token, try to get FCM token
    Messaging.messaging().token { token, error in
      if let error = error {
        print("❌ Error fetching FCM token after APNs registration: \(error)")
      } else if let token = token {
      }
    }
  }

  // Handle registration failure
  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    print("❌ Failed to register for remote notifications: \(error)")
  }
}

// MARK: - MessagingDelegate
extension AppDelegate: MessagingDelegate {
  func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {

    // Send token to Flutter via method channel
    if let token = fcmToken {
      fcmMethodChannel?.invokeMethod("onTokenRefresh", arguments: token)
    }

    // Also post to NotificationCenter for backward compatibility
    let dataDict: [String: String] = ["token": fcmToken ?? ""]
    NotificationCenter.default.post(
      name: Notification.Name("FCMToken"),
      object: nil,
      userInfo: dataDict
    )
  }
}

// MARK: - UNUserNotificationCenterDelegate
extension AppDelegate {
  // Handle foreground notifications
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler:
      @escaping (UNNotificationPresentationOptions)
      -> Void
  ) {
    let userInfo = notification.request.content.userInfo
    print("📬 Foreground notification: \(userInfo)")

    // Send to Flutter
    if let fcmChannel = fcmMethodChannel {
      fcmChannel.invokeMethod("onMessageReceived", arguments: userInfo)
    }

    // Show notification even when app is in foreground
    // FlutterFire forwards to this original delegate when one exists.
    // Enforce silent foreground presentation here, not just in Dart settings.
    super.userNotificationCenter(center, willPresent: notification) { options in
      let foregroundOptions = options.subtracting(.sound)
      NSLog("Merchant foreground presentation: systemSound=false")
      completionHandler(foregroundOptions)
    }
  }

  // Handle notification tap
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let userInfo = response.notification.request.content.userInfo
    print("👆 Notification tapped: \(userInfo)")

    // Send to Flutter
    if let fcmChannel = fcmMethodChannel {
      fcmChannel.invokeMethod("onNotificationTapped", arguments: userInfo)
    }

    super.userNotificationCenter(center, didReceive: response, withCompletionHandler: completionHandler)
  }
}

final class NotificationSoundFiles: NSObject, FlutterPlugin {
 private var offerPlayer: AVAudioPlayer?
 private static let offerCueFilePattern = #"^(driver_original|driver_offer|online_chime|soft_chime|merchant_bell|first_nitification_sound|custom_[a-f0-9]{64})\.wav$"#
 static func register(with registrar: FlutterPluginRegistrar) {
  let channel=FlutterMethodChannel(name:"wizz/notification-sound-files",binaryMessenger:registrar.messenger())
  registrar.addMethodCallDelegate(NotificationSoundFiles(),channel:channel)
 }
 func handle(_ call: FlutterMethodCall,result: @escaping FlutterResult) {
  if call.method == "playOrderCue" { playOrderCue(call,result:result);return }
  guard call.method == "install" else { result(FlutterMethodNotImplemented);return }
  guard let args=call.arguments as? [String:Any],let name=args["file"] as? String,name.range(of:"^custom_[a-f0-9]{64}\\.wav$",options:.regularExpression) != nil,let value=args["bytes"] as? FlutterStandardTypedData,value.data.count>=44,value.data.count<=256000 else {result(FlutterError(code:"INVALID_SOUND",message:nil,details:nil));return}
  do {
   let dir=FileManager.default.urls(for:.libraryDirectory,in:.userDomainMask)[0].appendingPathComponent("Sounds",isDirectory:true)
   try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
   let file=dir.appendingPathComponent(name)
   if !FileManager.default.fileExists(atPath:file.path){try value.data.write(to:file,options:.atomic)}
   result(["path":file.path,"uri":file.absoluteString])
  } catch {result(FlutterError(code:"SOUND_INSTALL_FAILED",message:nil,details:nil))}
 }
}

extension NotificationSoundFiles {
 private func playOrderCue(_ call: FlutterMethodCall,result: @escaping FlutterResult) {
  guard UIApplication.shared.applicationState == .active else {
   let status:[String:Any]=["playing":false,"reason":"APP_NOT_ACTIVE","recordedAt":ISO8601DateFormatter().string(from:Date())]
   saveCueDiagnostic(status);result(status);return
  }
  guard let args=call.arguments as? [String:Any],let file=args["file"] as? String,
        file.range(of:Self.offerCueFilePattern,options:.regularExpression) != nil else {
   let status:[String:Any]=["playing":false,"reason":"INVALID_SOUND","recordedAt":ISO8601DateFormatter().string(from:Date())]
   saveCueDiagnostic(status);result(status);return
  }
  do {
   let session=AVAudioSession.sharedInstance()
   try session.setCategory(.playback,mode:.default,options:[.mixWithOthers])
   try session.setActive(true)
   let library=FileManager.default.urls(for:.libraryDirectory,in:.userDomainMask)[0].appendingPathComponent("Sounds",isDirectory:true)
   let custom=library.appendingPathComponent(file)
   let selected=file.hasPrefix("custom_") && FileManager.default.fileExists(atPath:custom.path) ? custom : Bundle.main.url(forResource:URL(fileURLWithPath:file).deletingPathExtension().lastPathComponent,withExtension:"wav")
   let fallback=Bundle.main.url(forResource:"first_nitification_sound",withExtension:"wav")
   guard let url=selected ?? fallback else {throw NSError(domain:"OfferAudio",code:1)}
   offerPlayer?.stop()
   do {offerPlayer=try AVAudioPlayer(contentsOf:url)}
   catch {guard let original=fallback else {throw error};offerPlayer=try AVAudioPlayer(contentsOf:original)}
   let volume=(args["volume"] as? NSNumber)?.floatValue ?? 0.8
   offerPlayer?.volume=max(0,min(1,volume))
   offerPlayer?.prepareToPlay()
   let playing=offerPlayer?.play() == true
   let status:[String:Any]=["playing":playing,"volume":session.outputVolume,"route":session.currentRoute.outputs.map{$0.portType.rawValue},"file":file,"recordedAt":ISO8601DateFormatter().string(from:Date())]
   saveCueDiagnostic(status)
   result(status)
  }catch {
   let error=error as NSError
   let status:[String:Any]=["playing":false,"reason":"NATIVE_AUDIO_FAILED","domain":error.domain,"code":error.code,"recordedAt":ISO8601DateFormatter().string(from:Date())]
   saveCueDiagnostic(status)
   result(status)
  }
 }
 private func saveCueDiagnostic(_ status:[String:Any]) {
  guard let dir=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask).first,
        let data=try? JSONSerialization.data(withJSONObject:status) else {return}
  try? FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
  try? data.write(to:dir.appendingPathComponent("merchant-order-audio-diagnostic.json"),options:.atomic)
 }
}

class SceneDelegate: FlutterSceneDelegate {
  private var privacyCover: UIView?

  override func sceneWillResignActive(_ scene: UIScene) {
    if let window, privacyCover == nil {
      let cover = UIView(frame: window.bounds)
      cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      cover.backgroundColor = .systemBackground
      window.addSubview(cover)
      privacyCover = cover
    }
    super.sceneWillResignActive(scene)
  }

  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    privacyCover?.removeFromSuperview()
    privacyCover = nil
  }

  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
      options connectionOptions: UIScene.ConnectionOptions) {
    guard let windowScene = scene as? UIWindowScene,
          let app = UIApplication.shared.delegate as? AppDelegate else { return }
    let controller = FlutterViewController(engine: app.appFlutterEngine, nibName: nil, bundle: nil)
    let sceneWindow = UIWindow(windowScene: windowScene)
    sceneWindow.rootViewController = controller
    window = sceneWindow
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    sceneWindow.makeKeyAndVisible()
  }
}

# Zajel R8 / ProGuard rules
# Keep Pigeon-generated platform APIs, codecs, and callbacks intact.
-keep class io.github.nawat_org.zajel.PlatformApi { *; }
-keep class io.github.nawat_org.zajel.NativeDataApi { *; }
-keep class io.github.nawat_org.zajel.NativeDataCallbacks { *; }
-keep class io.github.nawat_org.zajel.TransportApi { *; }
-keep class io.github.nawat_org.zajel.TransportEvents { *; }
-keep class io.github.nawat_org.zajel.IncomingActionCallbacks { *; }
-keep class io.github.nawat_org.zajel.NativeDeviceInfo { *; }
-keep class io.github.nawat_org.zajel.NativeAppInfo { *; }
-keep class io.github.nawat_org.zajel.NativePickedFile { *; }
-keep class io.github.nawat_org.zajel.NativeNetworkInfo { *; }
-keep class io.github.nawat_org.zajel.NativeDirectPeer { *; }
-keep class io.github.nawat_org.zajel.NativeWifiInfo { *; }
-keep class io.github.nawat_org.zajel.FlutterError { *; }
-keep class io.github.nawat_org.zajel.NativeDataServer { *; }
-keep class io.github.nawat_org.zajel.NativeSendClient { *; }
-keep class io.github.nawat_org.zajel.TransferService { *; }
-keep class io.github.nawat_org.zajel.WifiTransport { *; }
-keep class io.github.nawat_org.zajel.MainActivity { *; }

# Keep ZXing QR scanner (qr_code_scanner_plus) reflection/camera classes.
-keep class com.google.zxing.** { *; }
-keep class com.journeyapps.barcodescanner.** { *; }
-keep class net.touchcapture.qr.flutterqr.** { *; }
-dontwarn com.google.zxing.**

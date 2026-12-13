# YAN360 (Huquqda) — Android R8 / ProGuard Release Rules

# Save as: android/app/proguard-rules.pro



# Flutter wrapper & engine

-keep class io.flutter.app.** { *; }

-keep class io.flutter.plugin.** { *; }

-keep class io.flutter.util.** { *; }

-keep class io.flutter.view.** { *; }

-keep class io.flutter.** { *; }

-keep class io.flutter.plugins.** { *; }

-dontwarn io.flutter.embedding.**



# WebRTC (flutter_webrtc)

-keep class org.webrtc.** { *; }

-keep class com.cloudwebrtc.webrtc.** { *; }

-dontwarn org.webrtc.**

-dontwarn com.cloudwebrtc.webrtc.**



# Flutter Secure Storage & Android Keystore / Tink Crypto (E2EEv2)

-keep class com.it_nomads.fluttersecurestorage.** { *; }

-keep class androidx.security.crypto.** { *; }

-keep class com.google.crypto.tink.** { *; }

-dontwarn com.google.crypto.tink.**

-dontwarn javax.annotation.**



# Flutter CallKit Incoming (native lock-screen call UI)

-keep class com.hiennv.flutter_callkit_incoming.** { *; }

-dontwarn com.hiennv.flutter_callkit_incoming.**



# Flutter Local Notifications (scheduled/heads-up notifications & GSON)

-keep class com.dexterous.flutterlocalnotifications.** { *; }

-keep class com.google.gson.** { *; }

-keepattributes Signature

-keepattributes *Annotation*



# Firebase Messaging & Core

-keep class com.google.firebase.** { *; }

-keep class com.google.android.gms.** { *; }

-dontwarn com.google.firebase.**

-dontwarn com.google.android.gms.**



# Keep Kotlin coroutines & serialization metadata

-keepnames class kotlinx.coroutines.internal.MainDispatcherFactory {}

-keepnames class kotlinx.coroutines.CoroutineExceptionHandler {}

-dontwarn kotlinx.coroutines.**



# YAN360 native Android components (MainActivity, YanActiveCallService)

-keep class com.yan360.app.** { *; }


# JNA + UniFFI bindings are reached by reflection only; R8 cannot see the callers.
-keep class com.sun.jna.** { *; }
-keep class * implements com.sun.jna.** { *; }
-keep class dev.pocketdesk.ffi.** { *; }
# JNA ships a desktop AWT bridge that is dead on Android.
-dontwarn java.awt.**

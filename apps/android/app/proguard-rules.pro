# The JNI glue looks the BoltFFI bindings up by name; R8 cannot see those callers.
-keep class dev.pocketdesk.ffi.** { *; }

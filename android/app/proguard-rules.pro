# Release builds are shrunk. Google's scanner and text reader find these classes by the names in the manifest and make
# them with their empty constructor, but Google's own rule keeps only the classes. Without this both fail on every phone,
# and only in release builds. `tool/smoke/android.sh` uses both in one.
-keep class * implements com.google.firebase.components.ComponentRegistrar {
  <init>();
}

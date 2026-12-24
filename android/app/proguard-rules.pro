# ML Kit creates these by name. Its own rule keeps the classes but no longer
# their constructors since Android Gradle Plugin 9, and barcode scanning fails.
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    <init>();
}

# Rhino exposes built-in JS functions through runtime metadata. Keep its engine
# intact; the application, Dart code and unused Android dependencies may shrink.
-keep class org.mozilla.javascript.* { *; }
-keep class org.mozilla.javascript.ast.** { *; }
-keep class org.mozilla.javascript.regexp.** { *; }
-keep class org.mozilla.javascript.json.** { *; }
# VMBridge is located by class name during Rhino initialization.
-keep class org.mozilla.javascript.jdk18.** { *; }
-keep class org.mozilla.javascript.typedarrays.** { *; }
-keep class org.mozilla.javascript.v8dtoa.** { *; }
-keep class org.mozilla.javascript.xml.** { *; }
-keep class org.mozilla.javascript.xmlimpl.** { *; }
-keepattributes *Annotation*
# Desktop JavaBean serialization is never used: the isolated worker exposes only
# primitive values / Scriptable objects and denies all Java classes.
-dontwarn java.beans.BeanDescriptor
-dontwarn java.beans.BeanInfo
-dontwarn java.beans.IntrospectionException
-dontwarn java.beans.Introspector
-dontwarn java.beans.PropertyDescriptor

package com.arcshelf.plugin.sdk;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.res.AssetFileDescriptor;
import android.database.Cursor;
import android.net.Uri;
import android.os.Bundle;
import android.os.CancellationSignal;
import android.os.ParcelFileDescriptor;
import java.io.FileNotFoundException;
import org.json.JSONObject;

/** Streaming IPC transport; Android runs this provider under the plugin APK's UID. */
public final class FeaturePluginProvider extends ContentProvider {
    public static final String MIME = "application/vnd.arcshelf.feature+json";
    private SourcePluginService source;
    @Override public boolean onCreate() {
        try (java.io.InputStream input = getContext().getAssets().open("arcshelf-feature.json")) {
            java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream();
            byte[] buffer = new byte[4096]; int n;
            while ((n = input.read(buffer)) >= 0) { if (out.size() + n > 65536) throw new IllegalArgumentException("Descriptor too large"); out.write(buffer, 0, n); }
            JSONObject descriptor = new JSONObject(out.toString("UTF-8"));
            String name = descriptor.getString("service");
            if (!descriptor.getString("package_name").equals(getContext().getPackageName()) || !name.startsWith(getContext().getPackageName() + ".")) return false;
            source = (SourcePluginService) Class.forName(name, true, getContext().getClassLoader()).getDeclaredConstructor().newInstance();
            source.attachPluginContext(getContext());
            return true;
        } catch (Exception e) { return false; }
    }
    @Override public AssetFileDescriptor openTypedAssetFile(Uri uri, String mime, Bundle options, CancellationSignal signal) throws FileNotFoundException {
        if (source == null || !MIME.equals(mime) || !"/request".equals(uri.getPath()) || options == null) throw new FileNotFoundException("Unsupported plugin request");
        try {
            if (signal != null) signal.throwIfCanceled();
            ParcelFileDescriptor fd = source.openProviderRequest(options.getString("request"), signal);
            return new AssetFileDescriptor(fd, 0, AssetFileDescriptor.UNKNOWN_LENGTH);
        } catch (SecurityException e) { throw e; }
        catch (Exception e) { throw new FileNotFoundException(e.getMessage()); }
    }
    @Override public String getType(Uri uri) { return MIME; }
    @Override public Cursor query(Uri uri, String[] projection, String selection, String[] args, String order) { throw new UnsupportedOperationException(); }
    @Override public Uri insert(Uri uri, ContentValues values) { throw new UnsupportedOperationException(); }
    @Override public int delete(Uri uri, String selection, String[] args) { throw new UnsupportedOperationException(); }
    @Override public int update(Uri uri, ContentValues values, String selection, String[] args) { throw new UnsupportedOperationException(); }
    @Override public void shutdown() { if (source != null) source.onDestroy(); super.shutdown(); }
}

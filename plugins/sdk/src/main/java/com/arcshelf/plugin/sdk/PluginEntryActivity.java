package com.arcshelf.plugin.sdk;

import android.app.Activity;
import android.os.Bundle;

/** User-initiated activation releases Android 15's newly-installed/stopped state. */
public final class PluginEntryActivity extends Activity {
    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        setResult(RESULT_OK);
        finish();
    }
}

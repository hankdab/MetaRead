package com.cyberzen.yuanyue;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.ClipData;
import android.content.Intent;
import android.net.Uri;
import android.os.Build;
import android.view.View;
import android.view.WindowInsets;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceResponse;
import android.webkit.WebView;
import android.widget.Toast;

import java.io.ByteArrayInputStream;
import java.util.Collections;
import java.util.LinkedHashSet;

abstract class ReaderActivity extends Activity {
    static final String LOCAL_HOST = "appassets.androidplatform.net";
    private static final int PICK_FILES = 3207;
    private ValueCallback<Uri[]> pending;

    final void installContent(View root) {
        if (Build.VERSION.SDK_INT >= 30) {
            getWindow().setDecorFitsSystemWindows(false);
            root.setOnApplyWindowInsetsListener((view, insets) -> {
                android.graphics.Insets safe = insets.getInsets(WindowInsets.Type.systemBars()
                        | WindowInsets.Type.displayCutout() | WindowInsets.Type.ime());
                view.setPadding(safe.left, safe.top, safe.right, safe.bottom);
                return WindowInsets.CONSUMED;
            });
        }
        setContentView(root);
    }

    static WebResourceResponse blocked() {
        return new WebResourceResponse("text/plain", "UTF-8", 403, "Forbidden",
                Collections.emptyMap(), new ByteArrayInputStream(new byte[0]));
    }

    class FileChromeClient extends WebChromeClient {
        private final boolean books;
        FileChromeClient(boolean books) {
            this.books = books;
        }

        @Override
        public boolean onShowFileChooser(WebView view, ValueCallback<Uri[]> callback, FileChooserParams params) {
            if (pending != null) return false;
            Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType("*/*")
                    .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, params.getMode() == FileChooserParams.MODE_OPEN_MULTIPLE);
            if (books) {
                intent.putExtra(Intent.EXTRA_MIME_TYPES, new String[]{
                        "text/plain", "application/epub+zip", "application/octet-stream", "application/zip"});
            }
            pending = callback;
            try {
                startActivityForResult(intent, PICK_FILES);
                return true;
            } catch (ActivityNotFoundException e) {
                pending = null;
                Toast.makeText(ReaderActivity.this, "无法打开系统文件选择器", Toast.LENGTH_SHORT).show();
                return false;
            }
        }
    }

    @Override
    protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (request != PICK_FILES || pending == null) return;
        LinkedHashSet<Uri> files = new LinkedHashSet<>();
        if (result == RESULT_OK && data != null) {
            ClipData clip = data.getClipData();
            if (clip == null) {
                addDocument(files, data.getData());
            } else {
                for (int i = 0; i < clip.getItemCount(); i++) addDocument(files, clip.getItemAt(i).getUri());
            }
        }
        ValueCallback<Uri[]> callback = pending;
        pending = null;
        callback.onReceiveValue(files.isEmpty() ? null : files.toArray(new Uri[0]));
    }

    private static void addDocument(LinkedHashSet<Uri> files, Uri uri) {
        if (uri != null && "content".equals(uri.getScheme())) files.add(uri);
    }

    // A destroyed WebView can no longer receive a file selection.
    final void forgetFileRequest() {
        pending = null;
    }

    @Override
    protected void onDestroy() {
        if (pending != null) pending.onReceiveValue(null);
        pending = null;
        super.onDestroy();
    }
}

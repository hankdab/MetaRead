package com.cyberzen.yuanyue;

import android.content.Intent;
import android.graphics.Color;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.view.Gravity;
import android.view.View;
import android.webkit.WebResourceError;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.webkit.MimeTypeMap;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;

import java.io.IOException;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;

public final class MainActivity extends ReaderActivity {
    private static final String HOME = "https://" + LOCAL_HOST + "/reader/index.html";
    private static final String SERVER = "yuanyue://server";
    private static final String POLICY = "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; "
            + "font-src 'self' data:; img-src 'self' data: blob:; connect-src 'self' blob:; "
            + "base-uri 'none'; form-action 'none'; frame-ancestors 'none'; worker-src 'none'";
    private WebView shelf;
    private FrameLayout root;

    @Override
    protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        int paper = Color.rgb(237, 235, 230);
        getWindow().setStatusBarColor(paper);
        int icons = View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR;
        if (Build.VERSION.SDK_INT >= 26) {
            icons |= View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR;
            getWindow().setNavigationBarColor(paper);
        }
        getWindow().getDecorView().setSystemUiVisibility(icons);
        root = new FrameLayout(this);
        root.setBackgroundColor(paper);
        installContent(root);
        try {
            shelf = new WebView(this);
        } catch (RuntimeException unavailable) {
            showRecovery("无法启动书架，请检查系统 WebView 是否可用。");
            return;
        }
        shelf.setBackgroundColor(paper);
        root.addView(shelf);

        WebSettings settings = shelf.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        settings.setSupportZoom(false);
        shelf.setWebChromeClient(new FileChromeClient(true));
        shelf.setWebViewClient(Build.VERSION.SDK_INT >= 26 ? new RendererClient() : new ShelfClient());
        shelf.loadUrl(HOME);
    }

    private class ShelfClient extends WebViewClient {
        @Override
        public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError error) {
            checkFailure(view, request);
        }

        @Override
        public void onReceivedHttpError(WebView view, WebResourceRequest request, WebResourceResponse response) {
            checkFailure(view, request);
        }

        private void checkFailure(WebView view, WebResourceRequest request) {
            Uri url = request.getUrl();
            String path = url.getPath();
            if (request.isForMainFrame() || (LOCAL_HOST.equals(url.getEncodedAuthority())
                    && path != null && (path.endsWith(".js") || path.endsWith(".css")))) {
                view.post(() -> failed(view));
            }
        }

        private boolean route(WebView view, String url, boolean main) {
            if (main && (SERVER.equals(url) || (SERVER + "/").equals(url)) && home(view.getUrl())) {
                startActivity(new Intent(MainActivity.this, ServerActivity.class));
            }
            return !main || !home(url);
        }

        @Override
        public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
            return route(view, request.getUrl().toString(), request.isForMainFrame());
        }

        @Override
        public boolean shouldOverrideUrlLoading(WebView view, String url) {
            return route(view, url, true);
        }

        @Override
        public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
            Uri uri = request.getUrl();
            String path = uri.getPath();
            if (!"GET".equals(request.getMethod()) || !"https".equals(uri.getScheme())
                    || !LOCAL_HOST.equals(uri.getEncodedAuthority()) || path == null
                    || !path.startsWith("/reader/") || path.contains("..") || path.contains("\\")
                    || path.indexOf(0) != -1 || (request.isForMainFrame() && !home(uri.toString()))) {
                return blocked();
            }
            Map<String, String> headers = new HashMap<>();
            headers.put("Content-Security-Policy", POLICY);
            headers.put("Cache-Control", "no-store");
            headers.put("X-Content-Type-Options", "nosniff");
            String mime = mimeType(path);
            try {
                return new WebResourceResponse(mime, mime.startsWith("text/") ? "UTF-8" : null,
                        200, "OK", headers, getAssets().open(path.substring(1)));
            } catch (IOException missing) {
                if (request.isForMainFrame() || path.endsWith(".js") || path.endsWith(".css")) {
                    runOnUiThread(() -> failed(view));
                }
                return blocked();
            }
        }
    }

    @android.annotation.TargetApi(26)
    private final class RendererClient extends ShelfClient {
        @Override
        public boolean onRenderProcessGone(WebView view, android.webkit.RenderProcessGoneDetail detail) {
            failed(view);
            return true;
        }
    }

    private void failed(WebView view) {
        if (view != shelf || isDestroyed() || isFinishing()) return;
        discardShelf();
        showRecovery("书架暂时无法显示。重新打开不会清除已保存的书籍和进度。");
    }

    private void discardShelf() {
        if (shelf == null) return;
        forgetFileRequest();
        WebView old = shelf;
        shelf = null;
        root.removeView(old);
        old.destroy();
    }

    private void showRecovery(String message) {
        LinearLayout panel = new LinearLayout(this);
        panel.setGravity(Gravity.CENTER);
        panel.setOrientation(LinearLayout.VERTICAL);
        int gap = Math.round(24 * getResources().getDisplayMetrics().density);
        panel.setPadding(gap, gap, gap, gap);
        TextView title = new TextView(this);
        title.setText(message);
        title.setTextSize(17);
        title.setTextColor(Color.rgb(28, 27, 26));
        title.setGravity(Gravity.CENTER);
        title.setPadding(0, 0, 0, gap);
        panel.addView(title);
        Button retry = new Button(this);
        retry.setText("重新打开书架");
        retry.setTextColor(Color.WHITE);
        retry.setBackgroundColor(Color.rgb(31, 63, 176));
        retry.setOnClickListener(button -> {
            button.setEnabled(false);
            recreate();
        });
        panel.addView(retry);
        root.addView(panel);
    }

    private static boolean home(String url) {
        return HOME.equals(url) || (url != null && url.startsWith(HOME + "#"));
    }

    private static String mimeType(String path) {
        String ext = path.substring(path.lastIndexOf('.') + 1).toLowerCase(Locale.ROOT);
        switch (ext) {
            case "js": return "text/javascript";
            case "css": return "text/css";
            case "html": return "text/html";
            case "txt": return "text/plain";
            case "otf": return "font/otf";
            case "svg": return "image/svg+xml";
            default:
                String mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext);
                return mime == null ? "application/octet-stream" : mime;
        }
    }

    @Override
    public void onBackPressed() {
        WebView current = shelf;
        if (current == null) {
            super.onBackPressed();
            return;
        }
        current.evaluateJavascript("typeof window.YuanYueBack === 'function' && window.YuanYueBack()", handled -> {
            if (current == shelf && !"true".equals(handled) && !isFinishing() && !isDestroyed()) super.onBackPressed();
        });
    }

    @Override
    protected void onDestroy() {
        discardShelf();
        super.onDestroy();
    }
}

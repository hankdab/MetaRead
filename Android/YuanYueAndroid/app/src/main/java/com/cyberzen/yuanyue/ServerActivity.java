package com.cyberzen.yuanyue;

import android.app.DownloadManager;
import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.Bundle;
import android.os.Environment;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.webkit.DownloadListener;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.webkit.URLUtil;
import android.widget.Button;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;
import android.widget.Toast;

import java.net.URI;
import java.net.URISyntaxException;
import java.util.Locale;

public final class ServerActivity extends ReaderActivity {
    private static final String PREFS = "yuanyue";
    private static final String PREF_SERVER_URL = "server_url";

    private final int bgColor = Color.rgb(17, 28, 26);
    private final int surfaceColor = Color.rgb(24, 40, 37);
    private final int elevatedColor = Color.rgb(30, 48, 44);
    private final int accentColor = Color.rgb(217, 196, 140);
    private final int inkColor = Color.rgb(242, 235, 217);
    private final int mutedColor = Color.rgb(170, 184, 178);

    private SharedPreferences prefs;
    private WebView webView;
    private ProgressBar progressBar;
    private TextView subtitleView;
    private FrameLayout root;
    private View launchCover;
    private View errorOverlay;
    private View addressOverlay;
    private volatile URI server;
    private String currentUrl;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        prefs = getSharedPreferences(PREFS, MODE_PRIVATE);
        currentUrl = prefs.getString(PREF_SERVER_URL, "");

        configureWindow();
        buildContent();
        configureWebView();
        if (parseServer(normalizeUrl(currentUrl)) == null) {
            progressBar.setVisibility(View.GONE);
            subtitleView.setText("请设置阅读服务器");
            showAddressPanel();
            return;
        }
        showLaunchCover();
        load(currentUrl);
    }

    private void configureWindow() {
        Window window = getWindow();
        window.setStatusBarColor(surfaceColor);
        window.setNavigationBarColor(bgColor);
    }

    private void buildContent() {
        root = new FrameLayout(this);
        root.setBackgroundColor(bgColor);

        LinearLayout column = new LinearLayout(this);
        column.setOrientation(LinearLayout.VERTICAL);
        root.addView(column, matchFrame());

        column.addView(buildToolbar(), new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, dp(58)));

        progressBar = new ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
        progressBar.setMax(100);
        progressBar.setProgress(8);
        column.addView(progressBar, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, dp(3)));

        webView = new WebView(this);
        column.addView(webView, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));

        installContent(root);
    }

    private View buildToolbar() {
        LinearLayout toolbar = new LinearLayout(this);
        toolbar.setOrientation(LinearLayout.HORIZONTAL);
        toolbar.setGravity(Gravity.CENTER_VERTICAL);
        toolbar.setPadding(dp(14), dp(6), dp(10), dp(6));
        toolbar.setBackgroundColor(surfaceColor);

        Button home = pillButton("书架", elevatedColor, inkColor);
        home.setOnClickListener(view -> finish());
        toolbar.addView(home, new LinearLayout.LayoutParams(dp(54), dp(38)));
        LinearLayout titles = new LinearLayout(this);
        titles.setOrientation(LinearLayout.VERTICAL);
        titles.setGravity(Gravity.CENTER_VERTICAL);
        titles.setPadding(dp(10), 0, dp(8), 0);

        TextView title = new TextView(this);
        title.setText(getString(R.string.app_name));
        title.setTextColor(inkColor);
        title.setTextSize(16);
        title.setSingleLine(true);
        titles.addView(title);

        subtitleView = new TextView(this);
        subtitleView.setTextColor(mutedColor);
        subtitleView.setTextSize(11);
        subtitleView.setSingleLine(true);
        titles.addView(subtitleView);

        toolbar.addView(titles, new LinearLayout.LayoutParams(0,
                ViewGroup.LayoutParams.MATCH_PARENT, 1f));

        Button refresh = pillButton("↻", elevatedColor, inkColor);
        refresh.setOnClickListener(view -> {
            if (server == null) showAddressPanel();
            else webView.reload();
        });
        toolbar.addView(refresh, new LinearLayout.LayoutParams(dp(42), dp(42)));

        Button address = pillButton("地址", accentColor, bgColor);
        address.setOnClickListener(view -> showAddressPanel());
        LinearLayout.LayoutParams addressParams = new LinearLayout.LayoutParams(dp(64), dp(38));
        addressParams.leftMargin = dp(8);
        toolbar.addView(address, addressParams);

        return toolbar;
    }

    private void configureWebView() {
        WebSettings settings = webView.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setDatabaseEnabled(true);
        settings.setLoadWithOverviewMode(true);
        settings.setUseWideViewPort(true);
        settings.setSupportZoom(false);
        settings.setBuiltInZoomControls(false);
        settings.setDisplayZoomControls(false);
        settings.setCacheMode(WebSettings.LOAD_DEFAULT);
        settings.setUserAgentString(settings.getUserAgentString() + " YuanYueAndroid/0.2");
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);

        webView.setWebViewClient(new WebViewClient() {
            // Android 8+ may share the renderer with the local shelf. Both clients must handle its exit.
            @Override
            public boolean onRenderProcessGone(WebView view, android.webkit.RenderProcessGoneDetail detail) {
                if (view == webView) {
                    forgetFileRequest();
                    webView = null;
                    if (view.getParent() instanceof ViewGroup parent) parent.removeView(view);
                    view.destroy();
                    Toast.makeText(ServerActivity.this, "阅读服务器页面已关闭，请从书架重新打开", Toast.LENGTH_SHORT).show();
                    finish();
                }
                return true;
            }

            @Override
            public boolean shouldOverrideUrlLoading(WebView view, String url) {
                return !allowed(url);
            }

            @Override
            public android.webkit.WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
                return allowed(request.getUrl().toString()) ? null : blocked();
            }

            @Override
            public void onPageStarted(WebView view, String url, android.graphics.Bitmap favicon) {
                if (!allowed(url)) {
                    view.stopLoading();
                    hideLaunchCover();
                    showErrorOverlay("已阻止跳转到其他服务器");
                    return;
                }
                progressBar.setVisibility(View.VISIBLE);
                progressBar.setProgress(12);
                removeErrorOverlay();
                subtitleView.setText(shortUrl(url));
            }

            @Override
            public void onPageFinished(WebView view, String url) {
                subtitleView.setText(shortUrl(url));
                progressBar.setProgress(100);
                progressBar.postDelayed(() -> progressBar.setVisibility(View.GONE), 180);
                hideLaunchCover();
            }

            @Override
            public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError error) {
                if (request.isForMainFrame()) {
                    showErrorOverlay("服务器暂时无法访问");
                    hideLaunchCover();
                }
            }

            @SuppressWarnings("deprecation")
            @Override
            public void onReceivedError(WebView view, int errorCode, String description, String failingUrl) {
                showErrorOverlay("服务器暂时无法访问");
                hideLaunchCover();
            }
        });

        webView.setWebChromeClient(new FileChromeClient(false) {
            @Override
            public void onProgressChanged(WebView view, int newProgress) {
                progressBar.setVisibility(newProgress >= 100 ? View.GONE : View.VISIBLE);
                progressBar.setProgress(newProgress);
            }

        });

        webView.setDownloadListener(downloadListener());
    }

    private DownloadListener downloadListener() {
        return (url, userAgent, contentDisposition, mimeType, contentLength) -> {
            if (!allowed(url)) return;
            try {
                String fileName = URLUtil.guessFileName(url, contentDisposition, mimeType);
                DownloadManager.Request request = new DownloadManager.Request(Uri.parse(url));
                request.addRequestHeader("User-Agent", userAgent);
                request.setTitle(fileName);
                request.setDescription("元阅下载");
                request.setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED);
                request.setDestinationInExternalPublicDir(Environment.DIRECTORY_DOWNLOADS, fileName);
                DownloadManager manager = (DownloadManager) getSystemService(DOWNLOAD_SERVICE);
                manager.enqueue(request);
                Toast.makeText(this, "已开始下载：" + fileName, Toast.LENGTH_SHORT).show();
            } catch (Exception exception) {
                Toast.makeText(this, "下载启动失败", Toast.LENGTH_SHORT).show();
            }
        };
    }

    private static URI parseServer(String url) {
        if (url == null) return null;
        try {
            URI uri = new URI(url);
            String host = uri.getHost();
            if (host == null || host.equalsIgnoreCase(LOCAL_HOST) || uri.getUserInfo() != null
                    || uri.getPort() > 65535 || !("https".equalsIgnoreCase(uri.getScheme())
                    || "http".equalsIgnoreCase(uri.getScheme()))) return null;
            return uri;
        } catch (URISyntaxException e) {
            return null;
        }
    }

    private static int port(URI uri) {
        if (uri.getPort() >= 0) return uri.getPort();
        return "https".equalsIgnoreCase(uri.getScheme()) ? 443 : 80;
    }

    private boolean allowed(String url) {
        URI target = parseServer(url);
        URI origin = server;
        return target != null && origin != null && origin.getHost().equalsIgnoreCase(target.getHost())
                && origin.getScheme().equalsIgnoreCase(target.getScheme()) && port(origin) == port(target);
    }

    private boolean load(String url) {
        String normalized = normalizeUrl(url);
        URI parsed = parseServer(normalized);
        if (parsed == null) return false;
        webView.stopLoading();
        server = parsed;
        currentUrl = normalized;
        prefs.edit().putString(PREF_SERVER_URL, currentUrl).apply();
        subtitleView.setText(shortUrl(currentUrl));
        webView.loadUrl(currentUrl);
        return true;
    }

    private String normalizeUrl(String raw) {
        String value = raw == null ? "" : raw.trim();
        if (value.isEmpty()) return null;
        String lower = value.toLowerCase(Locale.ROOT);
        if (!lower.startsWith("http://") && !lower.startsWith("https://")) {
            if (value.contains("://")) return null;
            value = "http://" + value;
        }
        if (!value.endsWith("/")) {
            value += "/";
        }
        return value;
    }

    private String shortUrl(String url) {
        if (url == null) {
            return "";
        }
        return url.replace("http://", "").replace("https://", "");
    }

    private void showLaunchCover() {
        if (launchCover != null) {
            root.removeView(launchCover);
        }
        LinearLayout cover = new LinearLayout(this);
        cover.setOrientation(LinearLayout.VERTICAL);
        cover.setGravity(Gravity.CENTER);
        cover.setBackgroundColor(bgColor);

        ImageView hero = new ImageView(this);
        hero.setImageResource(R.drawable.loading_hero);
        hero.setAdjustViewBounds(true);
        hero.setScaleType(ImageView.ScaleType.FIT_CENTER);
        cover.addView(hero, new LinearLayout.LayoutParams(dp(148), dp(230)));

        ProgressBar spinner = new ProgressBar(this);
        LinearLayout.LayoutParams spinnerParams = new LinearLayout.LayoutParams(dp(34), dp(34));
        spinnerParams.topMargin = dp(18);
        cover.addView(spinner, spinnerParams);

        launchCover = cover;
        root.addView(launchCover, matchFrame());
    }

    private void hideLaunchCover() {
        if (launchCover != null) {
            root.removeView(launchCover);
            launchCover = null;
        }
    }

    private void showErrorOverlay(String message) {
        removeErrorOverlay();
        LinearLayout panel = new LinearLayout(this);
        panel.setOrientation(LinearLayout.VERTICAL);
        panel.setGravity(Gravity.CENTER);
        panel.setPadding(dp(30), dp(30), dp(30), dp(30));
        panel.setBackgroundColor(Color.argb(238, 17, 28, 26));

        ImageView hero = new ImageView(this);
        hero.setImageResource(R.drawable.loading_hero);
        hero.setAdjustViewBounds(true);
        hero.setAlpha(0.85f);
        panel.addView(hero, new LinearLayout.LayoutParams(dp(124), dp(190)));

        TextView title = new TextView(this);
        title.setText(message);
        title.setTextColor(inkColor);
        title.setTextSize(19);
        title.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams titleParams = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        titleParams.topMargin = dp(14);
        panel.addView(title, titleParams);

        TextView url = new TextView(this);
        url.setText(currentUrl);
        url.setTextColor(mutedColor);
        url.setTextSize(12);
        url.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams urlParams = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        urlParams.topMargin = dp(8);
        panel.addView(url, urlParams);

        LinearLayout actions = new LinearLayout(this);
        actions.setGravity(Gravity.CENTER);
        actions.setOrientation(LinearLayout.HORIZONTAL);

        Button retry = pillButton("重试", accentColor, bgColor);
        retry.setOnClickListener(view -> {
            removeErrorOverlay();
            webView.reload();
        });
        actions.addView(retry, new LinearLayout.LayoutParams(dp(92), dp(42)));

        Button address = pillButton("改地址", elevatedColor, inkColor);
        address.setOnClickListener(view -> showAddressPanel());
        LinearLayout.LayoutParams addressParams = new LinearLayout.LayoutParams(dp(102), dp(42));
        addressParams.leftMargin = dp(12);
        actions.addView(address, addressParams);

        LinearLayout.LayoutParams actionsParams = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        actionsParams.topMargin = dp(18);
        panel.addView(actions, actionsParams);

        Button home = pillButton("返回书架", surfaceColor, inkColor);
        home.setOnClickListener(view -> finish());
        LinearLayout.LayoutParams homeParams = new LinearLayout.LayoutParams(dp(206), dp(42));
        homeParams.topMargin = dp(10);
        panel.addView(home, homeParams);

        errorOverlay = panel;
        root.addView(errorOverlay, matchFrame());
    }

    private void removeErrorOverlay() {
        if (errorOverlay != null) {
            root.removeView(errorOverlay);
            errorOverlay = null;
        }
    }

    private void showAddressPanel() {
        if (addressOverlay != null) {
            root.removeView(addressOverlay);
        }
        FrameLayout overlay = new FrameLayout(this);
        overlay.setBackgroundColor(Color.argb(110, 0, 0, 0));
        overlay.setOnClickListener(view -> hideAddressPanel());

        LinearLayout sheet = new LinearLayout(this);
        sheet.setOrientation(LinearLayout.VERTICAL);
        sheet.setPadding(dp(20), dp(18), dp(20), dp(22));
        sheet.setBackground(roundRect(elevatedColor, 24));
        sheet.setOnClickListener(view -> {
        });

        TextView title = new TextView(this);
        title.setText("阅读服务器");
        title.setTextColor(inkColor);
        title.setTextSize(20);
        sheet.addView(title);

        EditText input = new EditText(this);
        input.setSingleLine(true);
        input.setText(currentUrl);
        input.setSelectAllOnFocus(false);
        input.setTextColor(inkColor);
        input.setHintTextColor(mutedColor);
        input.setHint(R.string.server_address_hint);
        input.setTextSize(15);
        input.setPadding(dp(14), 0, dp(14), 0);
        input.setBackground(roundRect(surfaceColor, 14));
        LinearLayout.LayoutParams inputParams = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, dp(48));
        inputParams.topMargin = dp(14);
        sheet.addView(input, inputParams);

        LinearLayout actions = new LinearLayout(this);
        actions.setOrientation(LinearLayout.HORIZONTAL);
        actions.setGravity(Gravity.RIGHT);

        Button cancel = pillButton("取消", surfaceColor, inkColor);
        cancel.setOnClickListener(view -> hideAddressPanel());
        actions.addView(cancel, new LinearLayout.LayoutParams(dp(86), dp(42)));

        Button save = pillButton("打开", accentColor, bgColor);
        save.setOnClickListener(view -> {
            String address = input.getText().toString().trim();
            if (address.isEmpty()) {
                input.setError(getString(R.string.server_address_hint));
            } else if (!load(address)) {
                input.setError("请输入有效的 HTTP 或 HTTPS 地址");
            } else {
                hideAddressPanel();
            }
        });
        LinearLayout.LayoutParams saveParams = new LinearLayout.LayoutParams(dp(92), dp(42));
        saveParams.leftMargin = dp(10);
        actions.addView(save, saveParams);

        LinearLayout.LayoutParams actionsParams = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        actionsParams.topMargin = dp(16);
        sheet.addView(actions, actionsParams);

        FrameLayout.LayoutParams sheetParams = new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM);
        sheetParams.leftMargin = dp(10);
        sheetParams.rightMargin = dp(10);
        sheetParams.bottomMargin = dp(10);
        overlay.addView(sheet, sheetParams);

        addressOverlay = overlay;
        root.addView(addressOverlay, matchFrame());
        input.requestFocus();
    }

    private void hideAddressPanel() {
        if (addressOverlay != null) {
            root.removeView(addressOverlay);
            addressOverlay = null;
            if (server == null) finish();
        }
    }

    private Button pillButton(String label, int background, int foreground) {
        Button button = new Button(this);
        button.setText(label);
        button.setTextColor(foreground);
        button.setTextSize(14);
        button.setAllCaps(false);
        button.setGravity(Gravity.CENTER);
        button.setPadding(0, 0, 0, 0);
        button.setBackground(roundRect(background, 999));
        return button;
    }

    private GradientDrawable roundRect(int color, int radiusDp) {
        GradientDrawable drawable = new GradientDrawable();
        drawable.setColor(color);
        drawable.setCornerRadius(dp(radiusDp));
        return drawable;
    }

    private FrameLayout.LayoutParams matchFrame() {
        return new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT);
    }

    private int dp(int value) {
        return (int) (value * getResources().getDisplayMetrics().density + 0.5f);
    }

    @Override
    public void onBackPressed() {
        if (addressOverlay != null) {
            hideAddressPanel();
            return;
        }
        if (webView == null) return;
        android.webkit.WebBackForwardList history = webView.copyBackForwardList();
        int index = history.getCurrentIndex();
        if (errorOverlay == null && index > 0 && allowed(history.getItemAtIndex(index - 1).getUrl())) {
            webView.goBack();
        } else {
            super.onBackPressed();
        }
    }

    @Override
    protected void onDestroy() {
        if (webView != null) {
            webView.destroy();
        }
        super.onDestroy();
    }
}

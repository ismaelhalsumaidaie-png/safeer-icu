package com.ismailhassan.icufollowup;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.app.NotificationManager;
import android.content.ClipData;
import android.content.ContentValues;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.graphics.Insets;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.print.PrintAttributes;
import android.print.PrintManager;
import android.provider.MediaStore;
import android.provider.Settings;
import android.view.View;
import android.view.WindowInsets;
import android.webkit.JavascriptInterface;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.util.Base64;
import android.widget.FrameLayout;
import android.widget.Toast;

import androidx.webkit.WebViewAssetLoader;

import java.io.DataInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;

/** Safeer ICU — developed by Dr. Ismail Hassan. Hosts the web app from the APK's assets over https. */
public class MainActivity extends Activity {

    private static final String HOST = "appassets.androidplatform.net";
    private static final String START = "https://" + HOST + "/assets/index.html";
    private WebView web;
    private ValueCallback<Uri[]> fileCb;
    private String camName;      // file the camera app is writing to
    private File lostPhoto;      // photo taken while Android had closed this screen
    private static final int PICK = 42;
    private static final int ASK_NOTIFY = 43;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(Color.parseColor("#0E7C86"));
        web = new WebView(this);
        web.setBackgroundColor(Color.parseColor("#F2F5F9"));
        root.addView(web, new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));

        if (Build.VERSION.SDK_INT >= 30) {
            root.setOnApplyWindowInsetsListener((v, insets) -> {
                Insets bars = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
                Insets ime = insets.getInsets(WindowInsets.Type.ime());
                v.setPadding(bars.left, bars.top, bars.right, Math.max(bars.bottom, ime.bottom));
                return WindowInsets.CONSUMED;
            });
        } else {
            root.setFitsSystemWindows(true);
        }

        final WebViewAssetLoader loader = new WebViewAssetLoader.Builder()
                .addPathHandler("/assets/", new WebViewAssetLoader.AssetsPathHandler(this))
                .build();

        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setDatabaseEnabled(true);
        s.setAllowFileAccess(false);
        s.setAllowContentAccess(false);
        s.setSupportZoom(false);

        web.setOverScrollMode(View.OVER_SCROLL_NEVER);
        // Enables confirm()/prompt() dialogs and the photo / file picker (camera or gallery).
        web.setWebChromeClient(new WebChromeClient() {
            @Override
            public boolean onShowFileChooser(WebView view, ValueCallback<Uri[]> cb, FileChooserParams params) {
                if (fileCb != null) fileCb.onReceiveValue(null);
                fileCb = cb;
                camName = null;
                boolean image = false;
                for (String t : params.getAcceptTypes()) if (t != null && t.startsWith("image")) image = true;
                Intent chooser;
                if (image && params.isCaptureEnabled()) {
                    // "Take photo": open the camera directly and let it write into our private cache.
                    camName = "photo_" + System.currentTimeMillis() + ".jpg";
                    Uri out = CamProvider.uriFor(MainActivity.this, camName);
                    chooser = new Intent(MediaStore.ACTION_IMAGE_CAPTURE);
                    chooser.putExtra(MediaStore.EXTRA_OUTPUT, out);
                    chooser.setClipData(ClipData.newRawUri("photo", out));
                    chooser.addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION | Intent.FLAG_GRANT_READ_URI_PERMISSION);
                } else {
                    Intent pick = new Intent(Intent.ACTION_GET_CONTENT);
                    pick.addCategory(Intent.CATEGORY_OPENABLE);
                    pick.setType(image ? "image/*" : "*/*");
                    if (params.getMode() == FileChooserParams.MODE_OPEN_MULTIPLE) pick.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true);
                    chooser = Intent.createChooser(pick, image ? "Choose photos" : "Choose file");
                }
                try {
                    startActivityForResult(chooser, PICK);
                } catch (Exception e) {
                    fileCb = null;
                    camName = null;
                    Toast.makeText(MainActivity.this, "Could not open the camera or gallery on this phone.", Toast.LENGTH_LONG).show();
                    return false;
                }
                return true;
            }
        });
        web.setWebViewClient(new WebViewClient() {
            @Override
            public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
                return loader.shouldInterceptRequest(request.getUrl());
            }

            @Override
            public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                Uri u = request.getUrl();
                if (HOST.equals(u.getHost())) return false;
                try { startActivity(new Intent(Intent.ACTION_VIEW, u)); } catch (Exception ignored) { }
                return true;
            }
        });
        web.addJavascriptInterface(new Bridge(), "Android");

        setContentView(root);
        if (savedInstanceState != null) camName = savedInstanceState.getString("camName");
        else CamProvider.clean(this);
        if (savedInstanceState == null || web.restoreState(savedInstanceState) == null) web.loadUrl(START + patientHash(getIntent()));
    }

    /** A tapped notification opens its patient. */
    private static String patientHash(Intent i) {
        String pid = i == null ? null : i.getStringExtra("pid");
        String tx = i == null ? null : i.getStringExtra("tab"), tab = "note".equals(tx) || "med".equals(tx) ? tx : "sum";
        return pid != null && pid.matches("[A-Za-z0-9_-]{1,80}") ? "#/p/" + pid + "/" + tab : "";
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        String h = patientHash(intent);
        if (!h.isEmpty()) web.evaluateJavascript("location.hash='" + h + "'", null);
    }

    void openPrint() {
        PrintManager pm = (PrintManager) getSystemService(PRINT_SERVICE);
        pm.print("Safeer ICU", web.createPrintDocumentAdapter("Safeer ICU"), new PrintAttributes.Builder().build());
    }

    /** Lets the web app print (handover sheet) and save its data export. */
    class Bridge {
        @JavascriptInterface
        @SuppressWarnings("deprecation")
        public int version() {
            try { return getPackageManager().getPackageInfo(getPackageName(), 0).versionCode; }
            catch (Exception e) { return 0; }
        }
        @JavascriptInterface
        public String deviceCode() { return Notify.code(MainActivity.this); }

        @JavascriptInterface
        public void notifyStart(String url, String key) {
            Notify.start(getApplicationContext(), url, key);
            runOnUiThread(() -> {
                if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED)
                    requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, ASK_NOTIFY);
            });
            notifyCheck();
        }

        @JavascriptInterface
        public void notifyStop() { Notify.stop(getApplicationContext()); }

        @JavascriptInterface
        public void notifyCheck() { new Thread(() -> Notify.poll(getApplicationContext())).start(); }

        @JavascriptInterface
        public String notifyState() { return getSystemService(NotificationManager.class).areNotificationsEnabled() ? "on" : "off"; }

        @JavascriptInterface
        public void notifySettings() {
            try { startActivity(new Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, getPackageName())); }
            catch (Exception ignored) { }
        }

        /** A photo taken while Android had closed this screen, as base64 JPEG (once), or "". */
        @JavascriptInterface
        public String takePhoto() {
            File f;
            synchronized (MainActivity.this) { f = lostPhoto; lostPhoto = null; }
            if (f == null) return "";
            byte[] b = new byte[(int) f.length()];
            try (DataInputStream in = new DataInputStream(new FileInputStream(f))) { in.readFully(b); }
            catch (Exception e) { return ""; }
            return Base64.encodeToString(b, Base64.NO_WRAP);
        }

        @JavascriptInterface
        public void print() { runOnUiThread(MainActivity.this::openPrint); }

        /** Share PDF: the page's print layout saved as a real-text PDF in this app's private cache, then the share sheet (no upload, no copy in Downloads).
         *  If this phone does not allow saving that way, the normal print screen opens instead, where "Save as PDF" does the same. */
        @JavascriptInterface
        public String sharePdf(String name) {
            final String safe0 = name.replaceAll("[^\\p{L}\\p{N}._-]+", "-");
            final String safe = safe0.endsWith(".pdf") ? safe0 : safe0 + ".pdf";
            runOnUiThread(() -> {
                try {
                    File f = new File(CamProvider.dir(MainActivity.this), safe);
                    PrintAttributes attrs = new PrintAttributes.Builder()
                            .setMediaSize(PrintAttributes.MediaSize.ISO_A4)
                            .setResolution(new PrintAttributes.Resolution("pdf", "pdf", 600, 600))
                            .setMinMargins(PrintAttributes.Margins.NO_MARGINS).build();
                    android.print.PdfSaver.save(web.createPrintDocumentAdapter(safe), attrs, f, new android.print.PdfSaver.Done() {
                        @Override public void ok(File out) {
                            runOnUiThread(() -> {
                                Uri uri = CamProvider.uriFor(MainActivity.this, out.getName());
                                Intent send = new Intent(Intent.ACTION_SEND).setType("application/pdf")
                                        .putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                                startActivity(Intent.createChooser(send, "Share PDF"));
                            });
                        }
                        @Override public void fail(String why) { runOnUiThread(() -> openPrint()); }
                    });
                } catch (Throwable t) { openPrint(); }
            });
            return "";
        }

        @JavascriptInterface
        public String save(String name, String text) {
            try {
                byte[] bytes = text.getBytes(StandardCharsets.UTF_8);
                if (Build.VERSION.SDK_INT >= 29) {
                    ContentValues cv = new ContentValues();
                    cv.put(MediaStore.Downloads.DISPLAY_NAME, name);
                    cv.put(MediaStore.Downloads.MIME_TYPE, "application/json");
                    Uri uri = getContentResolver().insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, cv);
                    try (OutputStream o = getContentResolver().openOutputStream(uri)) { o.write(bytes); }
                    return "Saved to Downloads: " + name;
                } else {
                    File f = new File(getExternalFilesDir(null), name);
                    try (OutputStream o = new FileOutputStream(f)) { o.write(bytes); }
                    return "Saved: " + f.getAbsolutePath();
                }
            } catch (Exception e) {
                return "Could not save: " + e.getMessage();
            }
        }
    }

    @Override
    public void onRequestPermissionsResult(int code, String[] perms, int[] results) {
        super.onRequestPermissionsResult(code, perms, results);
        if (code == ASK_NOTIFY && results.length > 0 && results[0] == PackageManager.PERMISSION_GRANTED)
            new Thread(() -> Notify.poll(getApplicationContext())).start();
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode != PICK) return;
        Uri[] result = null;
        if (camName != null) {
            // Some camera apps report "cancelled" or odd data; what counts is whether the file was written.
            File f = new File(CamProvider.dir(this), camName);
            if (f.length() > 0) {
                if (fileCb == null) { synchronized (this) { lostPhoto = f; } }
                else result = new Uri[]{CamProvider.uriFor(this, camName)};
            }
            camName = null;
        } else if (resultCode == RESULT_OK && data != null) {
            if (data.getClipData() != null && data.getClipData().getItemCount() > 0) {
                int n = data.getClipData().getItemCount();
                result = new Uri[n];
                for (int i = 0; i < n; i++) result[i] = data.getClipData().getItemAt(i).getUri();
            } else if (data.getData() != null) {
                result = new Uri[]{data.getData()};
            }
        }
        if (fileCb == null) return;
        fileCb.onReceiveValue(result);
        fileCb = null;
    }

    @Override
    protected void onSaveInstanceState(Bundle outState) {
        super.onSaveInstanceState(outState);
        web.saveState(outState);
        outState.putString("camName", camName);
    }

    @Override
    @SuppressWarnings("deprecation")
    public void onBackPressed() {
        web.evaluateJavascript("window.appBack?window.appBack():false", result -> {
            if ("true".equals(result)) return;
            new AlertDialog.Builder(this)
                    .setTitle("Exit Safeer ICU?")
                    .setPositiveButton("Exit", (d, w) -> finish())
                    .setNegativeButton("Stay", null)
                    .show();
        });
    }

    @Override
    protected void onDestroy() {
        if (web != null) web.destroy();
        super.onDestroy();
    }
}

package dev.junx.uniotp;

import android.Manifest;
import android.app.Activity;
import android.content.*;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.*;
import android.security.keystore.*;
import android.util.AtomicFile;
import android.util.Base64;
import android.view.*;
import android.webkit.*;
import android.widget.FrameLayout;
import org.json.JSONObject;

import java.io.*;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.util.Arrays;
import java.util.concurrent.*;
import javax.crypto.*;
import javax.crypto.spec.GCMParameterSpec;
import javax.net.ssl.HttpsURLConnection;

public final class MainActivity extends Activity {
    private static final String ORIGIN = "https://appassets.androidplatform.net/";
    private static final String HOME = ORIGIN + "index.html";
    private static final String ENDPOINT = "https://uniotp-sync.aod-jo.workers.dev/v1/vault";
    private static final boolean PLAY = "play".equals(BuildConfig.BUILD_TYPE);
    private static final String ALIAS = "UniOTP.local.v1";
    private static final ExecutorService DISK = Executors.newSingleThreadExecutor();
    private static final ExecutorService NETWORK = Executors.newFixedThreadPool(2);
    private WebView web;
    private PermissionRequest camera;
    private SharedPreferences preferences;
    private ValueCallback<Uri[]> picker;

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        preferences = getSharedPreferences("appearance", MODE_PRIVATE);
        FrameLayout frame = new FrameLayout(this);
        web = new WebView(this);
        frame.addView(web);
        setContentView(frame);
        if (Build.VERSION.SDK_INT >= 30) {
            getWindow().setDecorFitsSystemWindows(false);
            frame.setOnApplyWindowInsetsListener((view, insets) -> {
                var edges = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.ime() |
                    WindowInsets.Type.displayCutout());
                view.setPadding(edges.left, edges.top, edges.right, edges.bottom);
                return WindowInsets.CONSUMED;
            });
        }
        web.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS);
        WebSettings settings = web.getSettings();
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        settings.setJavaScriptEnabled(true);
        settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        CookieManager.getInstance().setAcceptCookie(false);
        web.setWebViewClient(new WebViewClient() {
            @Override public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest r) {
                return true;
            }
            @Override public WebResourceResponse shouldInterceptRequest(WebView v, WebResourceRequest r) {
                String url = r.getUrl().toString();
                if (url.startsWith(ORIGIN)) {
                    String name = url.substring(ORIGIN.length());
                    String mime = switch (name) {
                        case "index.html" -> "text/html";
                        case "style.css" -> "text/css";
                        case "main.js" -> "text/javascript";
                        case "icon.png" -> "image/png";
                        case "licenses.txt" -> "text/plain";
                        default -> null;
                    };
                    if (mime != null) try {
                        return new WebResourceResponse(mime, "UTF-8", getAssets().open(name));
                    } catch (IOException ignored) {}
                }
                return new WebResourceResponse("text/plain", "UTF-8", 403, "Forbidden", null, null);
            }
        });
        web.setWebChromeClient(new WebChromeClient() {
            @Override public void onPermissionRequest(PermissionRequest req) {
                if (!ORIGIN.equals(req.getOrigin().toString().replaceAll("/+$", "") + "/") || !HOME.equals(web.getUrl()) ||
                    !Arrays.asList(req.getResources()).contains(PermissionRequest.RESOURCE_VIDEO_CAPTURE) || camera != null) {
                    req.deny();
                } else if (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
                    req.grant(new String[]{PermissionRequest.RESOURCE_VIDEO_CAPTURE});
                } else {
                    camera = req;
                    requestPermissions(new String[]{Manifest.permission.CAMERA}, 1);
                }
            }
            @Override public void onPermissionRequestCanceled(PermissionRequest req) {
                if (req == camera) camera = null;
            }
            @Override public boolean onShowFileChooser(WebView v, ValueCallback<Uri[]> result, FileChooserParams params) {
                if (!HOME.equals(v.getUrl()) || picker != null) return false;
                picker = result;
                try {
                    startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT)
                        .addCategory(Intent.CATEGORY_OPENABLE).setType("image/*"), 2);
                } catch (ActivityNotFoundException e) { picker = null; return false; }
                return true;
            }
        });
        web.addJavascriptInterface(new Bridge(), "UniOTP");
        if (Build.VERSION.SDK_INT >= 33) getOnBackInvokedDispatcher().registerOnBackInvokedCallback(
            android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT, this::handleBack);
        web.loadUrl(HOME);
    }

    private void handleBack() {
        web.evaluateJavascript("window.back?.() === true", handled -> {
            if (!"true".equals(handled)) moveTaskToBack(true);
        });
    }
    // Android 13+ uses the OnBackInvokedCallback registered in onCreate.
    @android.annotation.SuppressLint("GestureBackNavigation")
    @Override public void onBackPressed() { handleBack(); }
    @Override protected void onStop() {
        if (picker == null && camera == null) web.evaluateJavascript("window.hideApp?.()", null);
        super.onStop();
    }
    @Override protected void onDestroy() {
        web.removeJavascriptInterface("UniOTP");
        web.destroy();
        super.onDestroy();
    }
    @Override public void onRequestPermissionsResult(int code, String[] permissions, int[] results) {
        super.onRequestPermissionsResult(code, permissions, results);
        if (code != 1 || camera == null) return;
        if (results.length > 0 && results[0] == PackageManager.PERMISSION_GRANTED && HOME.equals(web.getUrl()))
            camera.grant(new String[]{PermissionRequest.RESOURCE_VIDEO_CAPTURE});
        else camera.deny();
        camera = null;
    }
    @Override protected void onActivityResult(int code, int result, Intent data) {
        super.onActivityResult(code, result, data);
        if (code != 2 || picker == null) return;
        Uri uri = result == RESULT_OK && data != null ? data.getData() : null;
        picker.onReceiveValue(uri != null && "content".equals(uri.getScheme()) ? new Uri[]{uri} : null);
        picker = null;
    }

    private final class Bridge {
        @JavascriptInterface public void send(String message) {
            runOnUiThread(() -> {
                if (isDestroyed() || !HOME.equals(web.getUrl())) return;
                try {
                    JSONObject args = new JSONObject(message);
                    int id = args.getInt("id");
                    String op = args.getString("op");
                    if ("dismissRelease".equals(op)) {
                        String version = args.optString("version");
                        if (!version.matches("[0-9]{1,9}[.][0-9]{1,9}[.][0-9]{1,9}")) { respond(id,null,true); return; }
                        preferences.edit().putString("dismissedReleaseVersion", version).apply();
                        respond(id,true,false);
                        return;
                    }
                    if ("openRelease".equals(op) || "privacy".equals(op) || "deleteAccountPage".equals(op)) {
                        String url;
                        if ("privacy".equals(op)) {
                            url = "https://uniotp-sync.aod-jo.workers.dev/privacy";
                        } else if ("deleteAccountPage".equals(op)) {
                            url = "https://uniotp-sync.aod-jo.workers.dev/delete-account";
                        } else if (PLAY) {
                            url = "https://play.google.com/store/apps/details?id=" + getPackageName();
                        } else {
                            String tag = args.optString("tag");
                            if (!tag.matches("v?[0-9]{1,9}[.][0-9]{1,9}[.][0-9]{1,9}")) { respond(id,null,true); return; }
                            url = "https://github.com/aodjo/UniOTP/releases/tag/" + tag;
                        }
                        try {
                            startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(url)));
                            respond(id,true,false);
                        } catch (ActivityNotFoundException e) { respond(id,null,true); }
                        return;
                    }
                    if ("preferences".equals(op)) {
                        JSONObject settings = new JSONObject()
                            .put("intro", preferences.getBoolean("intro", false))
                            .put("clear", preferences.getBoolean("clear", true))
                            .put("delay", preferences.getInt("delay", 30));
                        respond(id, settings, false);
                        return;
                    }
                    if ("appearance".equals(op)) {
                        int delay = args.optInt("delay", 30);
                        if (delay != 30 && delay != 60 && delay != 120) { respond(id,null,true); return; }
                        preferences.edit().putBoolean("intro",args.getBoolean("intro"))
                            .putBoolean("clear",args.getBoolean("clear")).putInt("delay",delay).apply();
                        respond(id,true,false);
                        return;
                    }
                    if ("pasteOTP".equals(op)) {
                        ClipboardManager board = getSystemService(ClipboardManager.class);
                        ClipData clip = hasWindowFocus() ? board.getPrimaryClip() : null;
                        CharSequence raw = clip == null || clip.getItemCount() == 0 ? null : clip.getItemAt(0).getText();
                        String text = raw == null ? "" : raw.toString().trim();
                        if (text.length() > 8192 || !text.regionMatches(true,0,"otpauth://totp/",0,15)) text = "";
                        respond(id,text,false);
                        return;
                    }
                    if ("copy".equals(op)) {
                        copy(args.getString("text"));
                        respond(id, true, false);
                        return;
                    }
                    (("request".equals(op) || "releases".equals(op)) ? NETWORK : DISK).execute(() -> {
                        try {
                            Object value = switch (op) {
                                case "buildInfo" -> new JSONObject().put("platform", "Android")
                                    .put("play", PLAY)
                                    .put("dismissed", preferences.getString("dismissedReleaseVersion", ""))
                                    .put("version", getPackageManager().getPackageInfo(getPackageName(), 0).versionName);
                                case "releases" -> getReleases();
                                case "load" -> read();
                                case "save" -> save(args.getString("data"));
                                case "request" -> request(args);
                                default -> throw new IllegalArgumentException();
                            };
                            respond(id, value, false);
                        } catch (Exception e) { respond(id, null, true); }
                    });
                } catch (Exception ignored) {}
            });
        }
    }

    private void respond(int id, Object value, boolean error) {
        runOnUiThread(() -> {
            if (isDestroyed() || !HOME.equals(web.getUrl())) return;
            try {
                JSONObject reply = new JSONObject().put("id", id).put("error", error)
                    .put("value", value == null ? JSONObject.NULL : value);
                web.evaluateJavascript("window.receive(JSON.parse(" + JSONObject.quote(reply.toString()) + "))", null);
            } catch (Exception ignored) {}
        });
    }

    private void copy(String text) {
        ClipboardManager board = getSystemService(ClipboardManager.class);
        String label = "UniOTP-" + java.util.UUID.randomUUID();
        ClipData clip = ClipData.newPlainText(label, text);
        PersistableBundle flags = new PersistableBundle();
        flags.putBoolean("android.content.extra.IS_SENSITIVE", true);
        clip.getDescription().setExtras(flags);
        board.setPrimaryClip(clip);
        if (!preferences.getBoolean("clear", true)) return;
        new Handler(Looper.getMainLooper()).postDelayed(() -> {
            ClipDescription current = board.getPrimaryClipDescription();
            if (current != null && label.equals(current.getLabel())) board.clearPrimaryClip();
        }, preferences.getInt("delay", 30) * 1000L);
    }

    private SecretKey key(boolean create) throws Exception {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        SecretKey existing = (SecretKey)store.getKey(ALIAS, null);
        if (existing != null || !create) return existing;
        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
        generator.init(new KeyGenParameterSpec.Builder(ALIAS,
            KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256).build());
        return generator.generateKey();
    }

    private AtomicFile file() { return new AtomicFile(new File(getNoBackupFilesDir(), "vault.bin")); }
    private String read() throws Exception {
        AtomicFile file = file();
        if (!file.getBaseFile().exists()) return null;
        byte[] record = file.readFully();
        Cipher aes = Cipher.getInstance("AES/GCM/NoPadding");
        aes.init(Cipher.DECRYPT_MODE, key(false), new GCMParameterSpec(128, record, 0, 12));
        return new String(aes.doFinal(record, 12, record.length - 12), StandardCharsets.UTF_8);
    }
    private boolean save(String text) throws Exception {
        Cipher aes = Cipher.getInstance("AES/GCM/NoPadding");
        aes.init(Cipher.ENCRYPT_MODE, key(true));
        byte[] encrypted = aes.doFinal(text.getBytes(StandardCharsets.UTF_8));
        AtomicFile file = file();
        FileOutputStream out = file.startWrite();
        try {
            out.write(aes.getIV());
            out.write(encrypted);
            file.finishWrite(out);
        } catch (Exception e) { file.failWrite(out); throw e; }
        return true;
    }

    private String getReleases() throws IOException {
        URL url = new URL("https://api.github.com/repos/aodjo/UniOTP/releases?per_page=20");
        HttpsURLConnection conn = (HttpsURLConnection)url.openConnection();
        try {
            conn.setInstanceFollowRedirects(false);
            conn.setConnectTimeout(8000);
            conn.setReadTimeout(10000);
            conn.setRequestProperty("User-Agent", "UniOTP");
            conn.setRequestProperty("Accept", "application/vnd.github+json");
            if (conn.getResponseCode() != 200) throw new IOException();
            try (InputStream in = conn.getInputStream()) {
                ByteArrayOutputStream data = new ByteArrayOutputStream();
                byte[] buffer = new byte[8192];
                int length;
                while ((length = in.read(buffer)) != -1) {
                    if (data.size() + length > 2097152) throw new IOException();
                    data.write(buffer, 0, length);
                }
                return data.toString("UTF-8");
            }
        } finally { conn.disconnect(); }
    }

    private JSONObject request(JSONObject args) throws Exception {
        boolean accountAPI = args.has("action");
        String action = args.optString("action");
        if (accountAPI && !action.matches("[a-z]+")) throw new IllegalArgumentException();
        String endpoint = accountAPI ? ENDPOINT.replace("/vault", "/account/") + action : ENDPOINT;
        HttpsURLConnection conn = (HttpsURLConnection)new URL(endpoint).openConnection();
        try {
            String method = accountAPI ? "POST" : args.getString("method");
            if (!method.matches("GET|PUT|POST")) throw new IllegalArgumentException();
            conn.setConnectTimeout(8000);
            conn.setReadTimeout(12000);
            conn.setInstanceFollowRedirects(false);
            conn.setUseCaches(false);
            conn.setRequestMethod(method);
            if (args.has("session")) conn.setRequestProperty("X-UniOTP-Session",args.getString("session"));
            if (accountAPI) {
                byte[] body = args.getJSONObject("payload").toString().getBytes(StandardCharsets.UTF_8);
                conn.setDoOutput(true);
                conn.setFixedLengthStreamingMode(body.length);
                conn.setRequestProperty("Content-Type", "application/json");
                try (OutputStream stream = conn.getOutputStream()) { stream.write(body); }
            } else {
                if (!args.has("session")) throw new IllegalArgumentException();
                conn.setRequestProperty("Authorization", "Bearer " + args.getString("token"));
                long revision = args.getLong("revision");
                if (revision > 0) conn.setRequestProperty(method.equals("GET") ? "If-None-Match" : "If-Match",
                    "\"" + revision + "\"");
                if (!method.equals("GET")) {
                    byte[] body = Base64.decode(args.getString("body"), Base64.NO_WRAP);
                    conn.setDoOutput(true);
                    conn.setFixedLengthStreamingMode(body.length);
                    conn.setRequestProperty("Content-Type", "application/octet-stream");
                    try (OutputStream stream = conn.getOutputStream()) { stream.write(body); }
                }
            }
            int status = conn.getResponseCode();
            ByteArrayOutputStream data = new ByteArrayOutputStream();
            if (status == 200) try (InputStream in = conn.getInputStream()) {
                byte[] buffer = new byte[8192];
                int n;
                while ((n = in.read(buffer)) != -1) {
                    if (data.size() + n > 262144) throw new IOException();
                    data.write(buffer, 0, n);
                }
            }
            if (accountAPI) return new JSONObject().put("status",status).put("data",data.toString("UTF-8"));
            return new JSONObject().put("status", status).put("tag", conn.getHeaderField("ETag"))
                .put("body", Base64.encodeToString(data.toByteArray(), Base64.NO_WRAP));
        } finally { conn.disconnect(); }
    }
}

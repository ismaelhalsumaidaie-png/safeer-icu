package com.ismailhassan.icufollowup;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.job.JobInfo;
import android.app.job.JobScheduler;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;

import com.google.firebase.messaging.FirebaseMessaging;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;

/**
 * Phone notifications. The phone holds one random code; the team server
 * answers "anything new for this phone?" (poll_device in supabase/notifications.sql) and gives each message once.
 * Asked at once while the app is running, when Google wakes the phone (PushService: a signal without patient
 * information), and as a fallback by Android about every 15 minutes.
 */
final class Notify {
    private static final String CHANNEL = "icu_events";
    private static final int JOB = 71;

    private Notify() { }

    private static SharedPreferences prefs(Context c) { return c.getSharedPreferences("notify", Context.MODE_PRIVATE); }

    static synchronized String code(Context c) {
        String code = prefs(c).getString("code", null);
        if (code == null) {
            byte[] b = new byte[32];
            new SecureRandom().nextBytes(b);
            StringBuilder s = new StringBuilder();
            for (byte x : b) s.append(String.format("%02x", x & 0xff));
            code = s.toString();
            prefs(c).edit().putString("code", code).apply();
        }
        return code;
    }

    static void start(Context c, String url, String key) {
        if (url == null || !url.matches("https://[a-z0-9-]+\\.supabase\\.co")) return;
        prefs(c).edit().putString("url", url).putString("key", key).putBoolean("on", true).apply();
        channel(c);
        JobScheduler js = c.getSystemService(JobScheduler.class);
        if (js.getPendingJob(JOB) == null) {
            js.schedule(new JobInfo.Builder(JOB, new ComponentName(c, NotifyJob.class))
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setPeriodic(15 * 60 * 1000L)
                    .setPersisted(true)
                    .build());
        }
        askToken(c);
    }

    static void stop(Context c) {
        prefs(c).edit().putBoolean("on", false).apply();
        c.getSystemService(JobScheduler.class).cancel(JOB);
        c.getSystemService(NotificationManager.class).cancelAll();
    }

    private static void channel(Context c) {
        NotificationChannel ch = new NotificationChannel(CHANNEL, "ICU patients and consultations", NotificationManager.IMPORTANCE_HIGH);
        ch.setDescription("Admissions, discharges, transfers, deaths and consultations");
        ch.setLockscreenVisibility(Notification.VISIBILITY_PRIVATE);
        c.getSystemService(NotificationManager.class).createNotificationChannel(ch);
    }

    /** Asks the server once and shows what is new. Call off the main thread. */
    static synchronized void poll(Context c) {
        SharedPreferences p = prefs(c);
        if (!p.getBoolean("on", false)) return;
        // Without permission the message would be lost: leave it on the server until notifications are allowed.
        if (!c.getSystemService(NotificationManager.class).areNotificationsEnabled()) return;
        try {
            String r = call(c, "poll_device", new JSONObject().put("code", code(c)));
            if (r == null) return;
            JSONArray a = new JSONArray(r);
            for (int i = a.length() - 1; i >= 0; i--) show(c, a.getJSONObject(i));   // oldest first
        } catch (Exception ignored) {
            // no network: the next check asks again
        }
    }

    /** Tells the team server where Google can wake this phone. Call off the main thread. */
    static void sendToken(Context c, String token) {
        if (token == null || !prefs(c).getBoolean("on", false)) return;
        try {
            call(c, "set_push_token", new JSONObject().put("code", code(c)).put("token", token));
        } catch (Exception ignored) {
            // sent again when the app is next opened
        }
    }

    private static void askToken(Context c) {
        try {
            FirebaseMessaging.getInstance().getToken().addOnSuccessListener(t -> new Thread(() -> sendToken(c, t)).start());
        } catch (Exception ignored) {
            // built without the Firebase file, or no Google services: the 15-minute check still works
        }
    }

    /** One call to the team server; the answer, or null when it refused. */
    private static String call(Context c, String name, JSONObject body) throws Exception {
        SharedPreferences p = prefs(c);
        String key = p.getString("key", "");
        HttpURLConnection h = (HttpURLConnection) new URL(p.getString("url", "") + "/rest/v1/rpc/" + name).openConnection();
        try {
            h.setConnectTimeout(15000);
            h.setReadTimeout(15000);
            h.setRequestMethod("POST");
            h.setDoOutput(true);
            h.setRequestProperty("Content-Type", "application/json");
            h.setRequestProperty("apikey", key);
            h.setRequestProperty("Authorization", "Bearer " + key);
            try (OutputStream o = h.getOutputStream()) {
                o.write(body.toString().getBytes(StandardCharsets.UTF_8));
            }
            if (h.getResponseCode() != 200) return null;
            ByteArrayOutputStream buf = new ByteArrayOutputStream();
            try (InputStream in = h.getInputStream()) {
                byte[] b = new byte[4096];
                for (int n; (n = in.read(b)) > 0; ) buf.write(b, 0, n);
            }
            return new String(buf.toByteArray(), StandardCharsets.UTF_8);
        } finally {
            h.disconnect();
        }
    }

    private static void show(Context c, JSONObject n) {
        int id = (int) (n.optLong("id") % Integer.MAX_VALUE);
        String title = n.optString("title"), body = n.optString("body");
        Intent open = new Intent(c, MainActivity.class)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP)
                .putExtra("pid", n.optString("patient_id"))
                .putExtra("tab", title.startsWith("Consultation") ? "note" : title.startsWith("New medication") ? "med" : "sum");
        PendingIntent pi = PendingIntent.getActivity(c, id, open, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        Notification hidden = new Notification.Builder(c, CHANNEL).setSmallIcon(R.drawable.ic_stat)
                .setContentTitle("Safeer ICU").setContentText("New ICU notification").build();
        channel(c);
        c.getSystemService(NotificationManager.class).notify(id, new Notification.Builder(c, CHANNEL)
                .setSmallIcon(R.drawable.ic_stat)
                .setColor(0xFF0E7C86)
                .setContentTitle(title)
                .setContentText(body.replace('\n', ' '))
                .setStyle(new Notification.BigTextStyle().bigText(body))
                .setContentIntent(pi)
                .setAutoCancel(true)
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .setPublicVersion(hidden)
                .build());
    }
}

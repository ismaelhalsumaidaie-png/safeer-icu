package com.ismailhassan.icufollowup;

import com.google.firebase.messaging.FirebaseMessagingService;
import com.google.firebase.messaging.RemoteMessage;

/** A wake-up signal from Google, without patient information: the text is then read from the team server. */
public class PushService extends FirebaseMessagingService {
    @Override
    public void onMessageReceived(RemoteMessage message) { Notify.poll(getApplicationContext()); }

    @Override
    public void onNewToken(String token) { Notify.sendToken(getApplicationContext(), token); }
}

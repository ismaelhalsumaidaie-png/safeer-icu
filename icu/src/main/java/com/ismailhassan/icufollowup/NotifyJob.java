package com.ismailhassan.icufollowup;

import android.app.job.JobParameters;
import android.app.job.JobService;

/** Android runs this about every 15 minutes while the app is closed. */
public class NotifyJob extends JobService {
    @Override
    public boolean onStartJob(JobParameters params) {
        new Thread(() -> {
            Notify.poll(getApplicationContext());
            jobFinished(params, false);
        }).start();
        return true;
    }

    @Override
    public boolean onStopJob(JobParameters params) { return false; }
}

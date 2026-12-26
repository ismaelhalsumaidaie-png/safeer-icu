package android.print;

import android.os.CancellationSignal;
import android.os.ParcelFileDescriptor;

import java.io.File;

/**
 * Saves a WebView's print layout straight to a PDF file, with real (selectable) text,
 * without opening the print screen. It sits in android.print because the two result
 * callbacks can only be created from inside this package.
 */
public class PdfSaver {
    public interface Done { void ok(File f); void fail(String why); }

    public static void save(final PrintDocumentAdapter a, PrintAttributes attrs, final File f, final Done d) {
        a.onStart();
        a.onLayout(null, attrs, null, new PrintDocumentAdapter.LayoutResultCallback() {
            @Override public void onLayoutFinished(PrintDocumentInfo info, boolean changed) {
                try {
                    final ParcelFileDescriptor pfd = ParcelFileDescriptor.open(f,
                            ParcelFileDescriptor.MODE_CREATE | ParcelFileDescriptor.MODE_TRUNCATE | ParcelFileDescriptor.MODE_READ_WRITE);
                    a.onWrite(new PageRange[]{PageRange.ALL_PAGES}, pfd, new CancellationSignal(), new PrintDocumentAdapter.WriteResultCallback() {
                        @Override public void onWriteFinished(PageRange[] pages) {
                            try { pfd.close(); } catch (Exception ignored) { }
                            a.onFinish();
                            d.ok(f);
                        }
                        @Override public void onWriteFailed(CharSequence why) {
                            try { pfd.close(); } catch (Exception ignored) { }
                            a.onFinish();
                            d.fail(String.valueOf(why));
                        }
                    });
                } catch (Exception e) { a.onFinish(); d.fail(String.valueOf(e.getMessage())); }
            }
            @Override public void onLayoutFailed(CharSequence why) { a.onFinish(); d.fail(String.valueOf(why)); }
        }, null);
    }
}

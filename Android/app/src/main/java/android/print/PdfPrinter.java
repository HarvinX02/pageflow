package android.print;

import android.os.CancellationSignal;
import android.os.ParcelFileDescriptor;

/**
 * Lives in android.print so it can construct the package-private layout/write callbacks
 * and drive a WebView print adapter straight into a file, without the system print UI.
 */
public final class PdfPrinter {
    public interface Done { void finished(boolean success); }

    private PdfPrinter() {}

    public static void print(final PrintDocumentAdapter adapter, final PrintAttributes attributes,
                             final ParcelFileDescriptor output, final Done done) {
        adapter.onStart();
        adapter.onLayout(null, attributes, new CancellationSignal(), new PrintDocumentAdapter.LayoutResultCallback() {
            @Override public void onLayoutFinished(PrintDocumentInfo info, boolean changed) {
                adapter.onWrite(new PageRange[]{PageRange.ALL_PAGES}, output, new CancellationSignal(),
                    new PrintDocumentAdapter.WriteResultCallback() {
                        @Override public void onWriteFinished(PageRange[] pages) { adapter.onFinish(); done.finished(true); }
                        @Override public void onWriteFailed(CharSequence error) { adapter.onFinish(); done.finished(false); }
                        @Override public void onWriteCancelled() { adapter.onFinish(); done.finished(false); }
                    });
            }
            @Override public void onLayoutFailed(CharSequence error) { adapter.onFinish(); done.finished(false); }
            @Override public void onLayoutCancelled() { adapter.onFinish(); done.finished(false); }
        }, null);
    }
}

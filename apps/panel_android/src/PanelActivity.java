package kz.intercity.panel;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.os.IBinder;
import android.widget.TextView;

public final class PanelActivity extends Activity {
    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        Uri url = Uri.parse(getString(R.string.panel_url));
        Intent tab = new Intent(Intent.ACTION_VIEW, url);
        tab.setPackage("com.android.chrome");
        Bundle customTab = new Bundle();
        customTab.putBinder("android.support.customtabs.extra.SESSION", (IBinder) null);
        tab.putExtras(customTab);
        try {
            startActivity(tab);
            finish();
        } catch (ActivityNotFoundException unavailable) {
            try {
                startActivity(new Intent(Intent.ACTION_VIEW, url));
                finish();
            } catch (ActivityNotFoundException noBrowser) {
                TextView message = new TextView(this);
                message.setText("Установите браузер с поддержкой уведомлений, например Chrome.");
                setContentView(message);
            }
        }
    }
}

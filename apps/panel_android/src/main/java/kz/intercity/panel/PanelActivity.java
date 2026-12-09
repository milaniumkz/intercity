package kz.intercity.panel;

import android.app.AlertDialog;
import com.google.androidbrowserhelper.trusted.LauncherActivity;
import com.google.androidbrowserhelper.trusted.TwaLauncher;

public final class PanelActivity extends LauncherActivity {
    @Override
    protected TwaLauncher.FallbackStrategy getFallbackStrategy() {
        return (context, builder, browser, completion) ->
            new AlertDialog.Builder(this)
                .setMessage("Для запуска панели установите или обновите Google Chrome.")
                .setPositiveButton(android.R.string.ok, (dialog, button) -> finish())
                .setOnCancelListener(dialog -> finish())
                .show();
    }
}

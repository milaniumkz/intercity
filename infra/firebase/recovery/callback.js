/* The provider code stays in memory; only the API exchanges it for tokens. */
(async function () {
  'use strict';
  const query = new URLSearchParams(location.search);
  const payload = {state: query.get('state'), code: query.get('code'), error: query.get('error')};
  history.replaceState(null, '', location.pathname);
  const status = document.getElementById('status');
  function returnToApplication() {
    if (/Android|iPhone|iPad|iPod/.test(navigator.userAgent) ||
        (navigator.maxTouchPoints > 1 && /Macintosh/.test(navigator.userAgent))) {
      location.href = 'com.milanium.intercity.recovery://complete';
      setTimeout(function () {
        if (document.visibilityState === 'visible') {
          location.replace('https://inter-city-pkzpps.firebaseapp.com/recovery/complete');
        }
      }, 1500);
    }
  }
  if (!payload.state || (!payload.code && !payload.error)) {
    status.textContent = 'Начните привязку или восстановление в приложении InterCity.';
    return;
  }
  try {
    let result;
    const origins = ['https://api.intercity.89-207-255-27.sslip.io', 'https://api.intercity.89-207-255-27.nip.io'];
    for (let attempt = 0; attempt < 4; attempt++) {
      const controller = new AbortController();
      const timeout = setTimeout(() => controller.abort(), 15000);
      try {
        const response = await fetch(origins[attempt % origins.length] + '/api/auth/recovery/browser/complete', {
          method: 'POST', headers: {'Content-Type': 'application/json'},
          body: JSON.stringify(payload), credentials: 'omit', cache: 'no-store',
          referrerPolicy: 'no-referrer', signal: controller.signal
        });
        if (!response.ok) throw new Error('Confirmation unavailable');
        result = await response.json();
        if (result.status !== 'pending') break;
      } catch (error) { if (attempt === 3) throw error; }
      finally { clearTimeout(timeout); }
      await new Promise(resolve => setTimeout(resolve, 1500));
    }
    const messages = {
      verified: 'Аккаунт подтверждён. Вернитесь в InterCity, чтобы завершить действие.',
      cancelled: 'Вход отменён. Вернитесь в InterCity и повторите попытку.',
      pending: 'Подтверждение обрабатывается. Вернитесь в InterCity.',
      failed: 'Не удалось подтвердить аккаунт. Начните вход в InterCity заново.'
    };
    status.textContent = messages[result.status] || messages.failed;
    if (['verified', 'cancelled', 'failed', 'pending'].includes(result.status)) {
      returnToApplication();
    }
  } catch (_) {
    status.textContent = 'Связь прервалась. Вернитесь в InterCity: приложение проверит результат. Если подтверждение не завершилось, начните вход заново.';
    returnToApplication();
  } finally {
    payload.code = null;
    payload.state = null;
  }
}());

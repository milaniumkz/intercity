import { randomBytes } from 'crypto';

export function recoveryCallbackPage(status: string) {
    const messages = {
        verified: 'Аккаунт подтверждён. Вернитесь в InterCity, чтобы завершить действие.',
        cancelled: 'Вход отменён. Вы можете вернуться в InterCity и повторить попытку.',
        pending: 'Подтверждение обрабатывается. Вернитесь в InterCity.',
        failed: 'Не удалось подтвердить аккаунт. Вернитесь в InterCity и начните вход заново.',
    };
    const nonce = randomBytes(18).toString('base64');
    return {
        csp: `default-src 'none'; script-src 'nonce-${nonce}'; style-src 'unsafe-inline'; base-uri 'none'; frame-ancestors 'none'`,
        html: `<!doctype html><html lang="ru"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="referrer" content="no-referrer"><title>InterCity — подтверждение аккаунта</title><style>body{font:18px system-ui;max-width:520px;margin:12vh auto;padding:24px}a{display:block;padding:16px;margin:16px 0;border-radius:12px;background:#7c2dff;color:white;text-decoration:none}</style><h1>InterCity</h1><p>${messages[status] || messages.failed}</p><a href="com.milanium.intercity.recovery://complete">Вернуться в приложение</a><p>Если вы открыли вход на сайте, вернитесь в исходную вкладку InterCity.</p><script nonce="${nonce}">if(/Android|iPhone|iPad|iPod/.test(navigator.userAgent)||(navigator.maxTouchPoints>1&&/Macintosh/.test(navigator.userAgent))){setTimeout(function(){location.href='com.milanium.intercity.recovery://complete'},100)}else if(window.opener){window.close()}</script></html>`,
    };
}

const escapeHtml = (value: string) =>
    value.replace(/[&<>"']/g, character => ({
        '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;',
    })[character]!);

export function referralInstallPage(code: string, playUrl: string | null, iosUrl: string | null) {
    const registrationQuery = new URLSearchParams({ ref: code, download: '1' }).toString();
    const register = (role: 'passenger' | 'driver') =>
        escapeHtml('/#/register/' + role + '?' + registrationQuery);
    const android = playUrl ? `<a href="${escapeHtml(playUrl)}">Скачать в Google Play</a>` : '';
    const iphone = iosUrl ? `<button type="button" id="iphone" data-store="${escapeHtml(iosUrl)}">Скачать на iPhone</button>
      <a id="iphone-manual" href="${escapeHtml(iosUrl)}" hidden style="display:none">Код скопирован вручную — открыть App Store</a>
      <script>
        const button = document.getElementById('iphone');
        const status = document.getElementById('status');
        const invitation = document.getElementById('invite');
        button.addEventListener('click', async () => {
          button.disabled = true;
          let copied = false;
          try {
            await navigator.clipboard.writeText(invitation.value);
            copied = true;
          } catch (_) {
            invitation.select();
            try { copied = document.execCommand('copy'); } catch (_) {}
          }
          if (copied) location.assign(button.dataset.store);
          else {
            status.textContent = 'Скопируйте ссылку из поля выше, затем откройте App Store.';
            const manual = document.getElementById('iphone-manual');
            manual.hidden = false;
            manual.style.display = 'block';
          }
          button.disabled = false;
        });
      </script>` : '';
    return `<!doctype html><html lang="ru"><meta charset="utf-8">
      <meta name="viewport" content="width=device-width,initial-scale=1">
      <title>Скачать InterCity по приглашению</title>
      <style>
        body{font:1rem system-ui,sans-serif;background:#f6f4fd;color:#211736;margin:0;padding:3rem 1rem}
        main{max-width:28rem;margin:auto;background:#fff;border-radius:1.25rem;padding:1.5rem}
        h1{font-size:1.75rem;margin-top:0}p{line-height:1.5}
        a,button{display:block;box-sizing:border-box;width:100%;padding:.9rem;margin:.65rem 0;border:0;border-radius:.75rem;background:#5630a7;color:white;text-align:center;text-decoration:none;font:inherit;font-weight:650;cursor:pointer}
        input{box-sizing:border-box;width:100%;padding:.6rem;font:inherit}
      </style>
      <main><h1>Скачать InterCity</h1>
      <p>Код приглашения <strong>${escapeHtml(code)}</strong>.</p>
      ${android}
      <p id="status" role="status"></p>
      ${iosUrl ? `<label for="invite">Приглашение для iPhone</label>
      <input id="invite" readonly value=""><p>Кнопка сохранит приглашение. Если iPhone спросит, разрешите вставку при регистрации.</p>
      <script>document.getElementById('invite').value = location.origin + '/ref/' + encodeURIComponent(document.querySelector('strong').textContent);</script>${iphone}` : ''}
      <p>Можно сначала зарегистрироваться в браузере с этим приглашением, а затем войти в приложение с тем же номером и паролем.</p>
      <a href="${register('passenger')}">Зарегистрироваться как пассажир</a>
      <a href="${register('driver')}">Зарегистрироваться как водитель</a>
      </main></html>`;
}

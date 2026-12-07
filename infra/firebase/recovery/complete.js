// The OS handles the verified app link before loading this page when installed.
// The fallback page never receives OAuth codes, grants or session credentials.
(function () {
  const ios = /iPhone|iPad|iPod/.test(navigator.userAgent) ||
    (navigator.maxTouchPoints > 1 && /Macintosh/.test(navigator.userAgent));
  if (ios) location.replace('https://apps.apple.com/app/id6754872589');
  else if (/Android/.test(navigator.userAgent)) {
    location.replace('https://play.google.com/store/apps/details?id=com.milanium.intercity');
  }
}());

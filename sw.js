// Service Worker: ホーム画面アプリ化と、プッシュ通知の受け口。
// キャッシュはしない (更新がすぐ反映されるように)。

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (e) => e.waitUntil(self.clients.claim()));

self.addEventListener('push', (e) => {
  let data = {};
  try { data = e.data ? e.data.json() : {}; } catch (_) {}
  const options = {
    body: data.body || 'あたらしいメッセージ',
    icon: 'icon-180.png',
    tag: data.tag,
  };
  // 送信取り消し: 同じ会話の通知を消して、「とりけされました」に置き換える (音は鳴らさない)
  if (data.replace) options.silent = true;
  e.waitUntil(
    (data.replace && data.tag
      ? self.registration.getNotifications({ tag: data.tag }).then((list) => list.forEach((n) => n.close()))
      : Promise.resolve()
    ).then(() => self.registration.showNotification(data.title || 'さくらトーク', options))
  );
});

self.addEventListener('notificationclick', (e) => {
  e.notification.close();
  e.waitUntil(
    self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((list) => {
      for (const c of list) if ('focus' in c) return c.focus();
      return self.clients.openWindow('./');
    })
  );
});

/** Select the native share control before layout using the payload it will send. */
export function nativeShareBootstrap(data) {
  const payload = JSON.stringify(data).replaceAll('<', '\\u003c');
  return `;(() => {
    try {
      const nav = window.navigator;
      if (typeof nav?.share === 'function' && (!nav.canShare || nav.canShare(${payload}))) {
        window.document.documentElement.setAttribute('data-native-share', '');
      }
    } catch {}
  })();`;
}

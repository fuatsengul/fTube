import Foundation

extension RemoteServer {
    /// The page served at `/`. Kept as one self-contained string — no assets to load, so it
    /// works the moment the server is up, and it's readable on a phone held in one hand.
    static let page = """
    <!doctype html>
    <html lang="en">
    <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
      <title>fTube</title>
      <style>
        :root { color-scheme: dark; }
        * { box-sizing: border-box; }
        body {
          margin: 0; min-height: 100vh;
          display: flex; flex-direction: column; align-items: center; justify-content: center;
          gap: 1.5rem; padding: 2rem 1.25rem;
          font: 16px/1.5 -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
          background: #0b0b0f; color: #f2f2f7;
        }
        h1 { margin: 0; font-size: 1.75rem; letter-spacing: -0.02em; }
        h1 span { color: #ff3b30; }
        p.hint { margin: 0; color: #8e8e93; font-size: 0.9rem; text-align: center; }
        form { width: 100%; max-width: 30rem; display: flex; flex-direction: column; gap: 0.75rem; }
        input {
          width: 100%; padding: 1rem; border-radius: 0.875rem;
          border: 1px solid #2c2c2e; background: #1c1c1e; color: inherit;
          font-size: 1rem; -webkit-appearance: none;
        }
        input:focus { outline: 2px solid #ff3b30; outline-offset: 1px; border-color: transparent; }
        button {
          padding: 1rem; border: 0; border-radius: 0.875rem;
          background: #ff3b30; color: #fff; font-size: 1rem; font-weight: 600;
          cursor: pointer; -webkit-appearance: none;
        }
        button:disabled { opacity: 0.5; }
        .switch-row {
          display: flex; align-items: center; justify-content: space-between; gap: 1rem;
          position: relative; padding: 0.75rem 1rem; border-radius: 0.875rem;
          border: 1px solid #2c2c2e; background: #1c1c1e; cursor: pointer;
          -webkit-tap-highlight-color: transparent;
        }
        .switch-row small { display: block; color: #8e8e93; font-size: 0.85rem; }
        .switch-row input { position: absolute; opacity: 0; width: 1px; height: 1px; padding: 0; }
        .switch {
          flex: none; position: relative; width: 51px; height: 31px;
          border-radius: 999px; background: #39393d; transition: background 0.2s;
        }
        .switch::after {
          content: ''; position: absolute; top: 2px; left: 2px;
          width: 27px; height: 27px; border-radius: 50%; background: #fff;
          box-shadow: 0 1px 3px rgba(0, 0, 0, 0.4); transition: transform 0.2s;
        }
        .switch-row input:checked + .switch { background: #5e5ce6; }
        .switch-row input:checked + .switch::after { transform: translateX(20px); }
        .switch-row input:focus-visible + .switch { outline: 2px solid #5e5ce6; outline-offset: 2px; }
        body.incognito button { background: #5e5ce6; }
        body.incognito input[type=text]:focus { outline-color: #5e5ce6; }
        #status { min-height: 1.5rem; text-align: center; font-size: 0.95rem; }
        .ok { color: #30d158; }
        .err { color: #ff453a; }
      </style>
    </head>
    <body>
      <h1>f<span>Tube</span></h1>
      <p class="hint">Paste a YouTube link and it plays on the Apple TV.</p>

      <form id="form">
        <input id="url" type="text" inputmode="url" autocomplete="off"
               autocapitalize="off" spellcheck="false"
               placeholder="YouTube link or magnet:?xt=..." required>
        <label class="switch-row" for="incognito">
          <span>
            Incognito
            <small>Plays without leaving anything in fTube's history.</small>
          </span>
          <input id="incognito" type="checkbox" role="switch">
          <span class="switch" aria-hidden="true"></span>
        </label>
        <button type="submit" id="go">Play on Apple TV</button>
      </form>

      <div id="status"></div>

      <script>
        const form = document.getElementById('form');
        const input = document.getElementById('url');
        const go = document.getElementById('go');
        const status = document.getElementById('status');
        const incognito = document.getElementById('incognito');

        // Remembered on this phone only, so the switch is where you left it next time.
        try { incognito.checked = localStorage.getItem('ftube.incognito') === '1'; } catch (e) {}
        function reflectIncognito() {
          document.body.classList.toggle('incognito', incognito.checked);
          go.textContent = incognito.checked ? 'Play privately on Apple TV' : 'Play on Apple TV';
        }
        incognito.addEventListener('change', () => {
          try { localStorage.setItem('ftube.incognito', incognito.checked ? '1' : '0'); } catch (e) {}
          reflectIncognito();
        });
        reflectIncognito();

        form.addEventListener('submit', async (event) => {
          event.preventDefault();
          go.disabled = true;
          status.textContent = 'Sending…';
          status.className = '';
          try {
            const response = await fetch('/play', {
              method: 'POST',
              headers: { 'Content-Type': 'application/json' },
              body: JSON.stringify({ url: input.value, incognito: incognito.checked })
            });
            const result = await response.json();
            if (response.ok) {
              const sent = result.kind === 'magnet'
                ? 'Sent to the TV — it may take a moment to find peers.'
                : 'Playing ' + result.videoId + '.';
              status.textContent = result.incognito ? sent + ' Nothing will be saved.' : sent;
              status.className = 'ok';
              input.value = '';
            } else {
              status.textContent = result.error || 'Something went wrong.';
              status.className = 'err';
            }
          } catch (error) {
            status.textContent = "Couldn't reach fTube. Is it still open on the TV?";
            status.className = 'err';
          }
          go.disabled = false;
          input.focus();
        });

        input.focus();
      </script>
    </body>
    </html>
    """
}

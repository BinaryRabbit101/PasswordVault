import type { CapacitorConfig } from '@capacitor/cli';

// Corgi Vault (docs/ios-app.md). The bundle ID must never change once a build has reached
// TestFlight. The app is a shell around the live vault over Tailscale: `server.url` loads the
// site itself, so `www/` only holds the page shown if that host can't be reached at all.
const config: CapacitorConfig = {
    appId: 'com.thecorgisquad.corgivault',
    appName: 'Corgi Vault',
    webDir: 'www',
    server: {
        url: 'https://minipc.jackal-hippocampus.ts.net:449/vault',
        errorPath: 'offline.html',
        // Capacitor treats any address that doesn't start with `url` (…/vault) as external and
        // hands it to Safari, so /login, /settings etc. need the whole host allowed.
        allowNavigation: ['minipc.jackal-hippocampus.ts.net'],
    },
    ios: {
        contentInset: 'never',
    },
};

export default config;

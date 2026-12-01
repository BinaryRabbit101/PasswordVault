import { createInertiaApp, router } from '@inertiajs/vue3';
import { initializeTheme } from '@/composables/useAppearance';
import AppLayout from '@/layouts/AppLayout.vue';
import AuthLayout from '@/layouts/AuthLayout.vue';
import SettingsLayout from '@/layouts/settings/Layout.vue';
import { initializeFlashToast } from '@/lib/flashToast';
import { hasPendingCode, isNativeApp } from '@/lib/nativeApp';

const appName = import.meta.env.VITE_APP_NAME || 'Laravel';

createInertiaApp({
    title: (title) => (title ? `${title} - ${appName}` : appName),
    layout: (name) => {
        switch (true) {
            case name === 'Welcome':
                return null;
            case name.startsWith('auth/'):
                return AuthLayout;
            case name.startsWith('settings/'):
                return [AppLayout, SettingsLayout];
            default:
                return AppLayout;
        }
    },
    progress: {
        color: '#4B5563',
    },
});

// This will set light / dark mode on page load...
initializeTheme();

// Service worker: PWA installability + web push. It never caches responses.
if ('serviceWorker' in navigator) {
    window.addEventListener('load', () => {
        navigator.serviceWorker.register('/serviceworker.js').catch(() => {});
    });
}

// Corgi Vault app: a 2FA setup link opened it. The app normally navigates to the setup page
// itself; this catches a cold launch where the vault list loaded first. The secret stays in
// the app until that page collects it.
if (isNativeApp()) {
    const openSetupIfWaiting = async () => {
        if (
            !window.location.pathname.endsWith('/vault/codes/setup') &&
            (await hasPendingCode())
        ) {
            router.visit('/vault/codes/setup');
        }
    };

    window.addEventListener('load', () => void openSetupIfWaiting());
    document.addEventListener('visibilitychange', () => {
        if (document.visibilityState === 'visible') {
            void openSetupIfWaiting();
        }
    });
}

// This will listen for flash toast data from the server...
initializeFlashToast();

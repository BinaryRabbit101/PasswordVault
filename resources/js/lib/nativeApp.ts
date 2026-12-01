/**
 * The Corgi Vault iPhone app (docs/ios-app.md) loads these pages in a
 * Capacitor shell, which injects `window.Capacitor`. The site ships no
 * Capacitor code of its own: it only talks to the app's one native plugin,
 * `CorgiVault`, through the bridge's `nativePromise`.
 */
type CapacitorBridge = {
    isNativePlatform?: () => boolean;
    getPlatform?: () => string;
    nativePromise?: (
        plugin: string,
        method: string,
        options?: Record<string, unknown>,
    ) => Promise<Record<string, unknown>>;
};

function bridge(): CapacitorBridge | null {
    const cap = (window as Window & { Capacitor?: CapacitorBridge }).Capacitor;

    return cap && typeof cap === 'object' ? cap : null;
}

/** True inside the Corgi Vault app, false in any browser. */
export function isNativeApp(): boolean {
    try {
        const cap = bridge();

        return (
            cap?.isNativePlatform?.() === true || cap?.getPlatform?.() === 'ios'
        );
    } catch {
        return false;
    }
}

/**
 * A 2FA setup link (otpauth://) the owner opened with Corgi Vault. The secret
 * only ever travels through the bridge: it is never put in a URL. Resolves
 * with the link once (the app forgets it), or null when nothing is waiting or
 * this isn't the app.
 */
export async function takePendingCode(): Promise<string | null> {
    const cap = bridge();

    if (!cap?.nativePromise) {
        return null;
    }

    const result = await cap.nativePromise('CorgiVault', 'takePendingCode');

    return typeof result?.uri === 'string' && result.uri !== ''
        ? result.uri
        : null;
}

/** Whether a setup link is waiting, without taking it. */
export async function hasPendingCode(): Promise<boolean> {
    try {
        const cap = bridge();

        if (!cap?.nativePromise) {
            return false;
        }

        const result = await cap.nativePromise('CorgiVault', 'hasPendingCode');

        return result?.pending === true;
    } catch {
        return false;
    }
}

/**
 * Hand this account's device key to the app, which keeps it in the shared
 * Keychain for the AutoFill extension and refreshes iOS's list of logins.
 * Resolves with how many logins it registered.
 */
export async function giveKeyToApp(key: string): Promise<number> {
    const cap = bridge();

    if (!cap?.nativePromise) {
        throw new Error('Not running inside Corgi Vault.');
    }

    const result = await cap.nativePromise('CorgiVault', 'saveKey', { key });

    return typeof result?.registered === 'number' ? result.registered : 0;
}

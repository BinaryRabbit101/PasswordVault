/**
 * Read a 2FA setup link (`otpauth://totp/Issuer:account?secret=…&issuer=…`).
 * Everything happens in the browser: the secret is never sent anywhere but
 * the item save, in a request body.
 */
export interface OtpSetup {
    secret: string;
    issuer: string;
    account: string;
    digits: number;
    period: number;
    algorithm: string;
}

export type OtpParse =
    { ok: true; setup: OtpSetup } | { ok: false; message: string };

export function parseOtpauth(uri: string): OtpParse {
    let url: URL;

    try {
        url = new URL(uri.trim());
    } catch {
        return { ok: false, message: 'That is not a 2FA setup link.' };
    }

    if (url.protocol !== 'otpauth:') {
        return { ok: false, message: 'That is not a 2FA setup link.' };
    }

    const type = url.hostname.toLowerCase();

    if (type === 'hotp') {
        return {
            ok: false,
            message:
                'Counter-based (HOTP) codes are not supported. Only time-based codes work.',
        };
    }

    if (type !== 'totp') {
        return { ok: false, message: 'That is not a time-based 2FA code.' };
    }

    const secret = (url.searchParams.get('secret') ?? '')
        .replace(/[\s=]+/g, '')
        .toUpperCase();

    if (!/^[A-Z2-7]+$/.test(secret)) {
        return { ok: false, message: 'The code has no usable secret.' };
    }

    let label = '';

    try {
        label = decodeURIComponent(url.pathname.replace(/^\/+/, ''));
    } catch {
        label = url.pathname.replace(/^\/+/, '');
    }

    const colon = label.indexOf(':');
    const labelIssuer = colon >= 0 ? label.slice(0, colon).trim() : '';
    const account = (colon >= 0 ? label.slice(colon + 1) : label).trim();
    const issuer = (url.searchParams.get('issuer') ?? labelIssuer).trim();

    return {
        ok: true,
        setup: {
            secret,
            issuer,
            account,
            digits: Number(url.searchParams.get('digits') ?? 6) || 6,
            period: Number(url.searchParams.get('period') ?? 30) || 30,
            algorithm: (
                url.searchParams.get('algorithm') ?? 'SHA1'
            ).toUpperCase(),
        },
    };
}

/** True when the vault's one-time-code field (SHA1, 6 digits, 30 s) can't make this code. */
export function isNonStandard(setup: OtpSetup): boolean {
    return (
        setup.digits !== 6 || setup.period !== 30 || setup.algorithm !== 'SHA1'
    );
}

/** Site names that look like a domain, from the issuer and the label's front part. */
export function domainGuesses(uri: string, setup: OtpSetup): string[] {
    const found = new Set<string>();

    for (const text of [setup.issuer, labelPrefix(uri)]) {
        const value = text.trim().toLowerCase();

        if (/^[a-z0-9-]+(\.[a-z0-9-]+)+$/.test(value)) {
            found.add(value);
        }
    }

    return [...found];
}

function labelPrefix(uri: string): string {
    try {
        const label = decodeURIComponent(
            new URL(uri.trim()).pathname.replace(/^\/+/, ''),
        );
        const colon = label.indexOf(':');

        return colon >= 0 ? label.slice(0, colon) : '';
    } catch {
        return '';
    }
}

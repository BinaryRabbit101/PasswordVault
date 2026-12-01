<?php

use App\Models\User;
use Laravel\Dusk\Browser;

test('a device key can be generated and is shown on the page', function () {
    $user = User::factory()->create();

    $this->browse(function (Browser $browser) use ($user) {
        $browser->loginAs($user)
            ->visit('/settings/phone')
            ->waitFor('@phone-key-panel')
            ->assertPresent('@no-device_token')
            ->click('@regenerate-device_token')
            ->waitFor('@token-device_token');

        expect(trim($browser->text('@token-device_token')))->toBe($user->fresh()->device_token);
    });
});

test('rolling a key asks first, then replaces it', function () {
    $user = User::factory()->create();
    $user->regeneratePhoneToken('fill_token');
    $original = $user->fresh()->fill_token;

    $this->browse(function (Browser $browser) use ($user, $original) {
        $browser->loginAs($user)
            ->visit('/settings/phone')
            ->waitFor('@token-fill_token')
            ->click('@regenerate-fill_token')
            ->waitForDialog()
            ->dismissDialog()
            ->assertSeeIn('@token-fill_token', $original)
            ->click('@regenerate-fill_token')
            ->waitForDialog()
            ->acceptDialog()
            ->waitUntilMissingText($original);

        $rolled = $user->fresh()->fill_token;

        expect($rolled)->not->toBe($original)
            ->and(trim($browser->text('@token-fill_token')))->toBe($rolled);
    });
});

test('revoking a key clears it', function () {
    $user = User::factory()->create();
    $user->regeneratePhoneToken('device_token');

    $this->browse(function (Browser $browser) use ($user) {
        $browser->loginAs($user)
            ->visit('/settings/phone')
            ->waitFor('@token-device_token')
            ->click('@revoke-device_token')
            ->waitForDialog()
            ->acceptDialog()
            ->waitFor('@no-device_token');
    });

    expect($user->fresh()->device_token)->toBeNull();
});

test('the device key is labelled X-Api-Token and the app button stays hidden in a browser', function () {
    $user = User::factory()->create();
    $user->regeneratePhoneToken('device_token');

    $this->browse(function (Browser $browser) use ($user) {
        $browser->loginAs($user)
            ->visit('/settings/phone')
            ->waitFor('@token-device_token')
            ->assertSee('Header X-Api-Token')
            ->assertMissing('@use-on-iphone-panel');
    });
});

test('inside the iPhone app the device key is handed to the app', function () {
    $user = User::factory()->create();
    $user->regeneratePhoneToken('device_token');
    $token = $user->fresh()->device_token;

    $this->browse(function (Browser $browser) use ($user, $token) {
        $browser->loginAs($user)
            ->visit('/settings/profile')
            ->waitFor('a[href$="/settings/phone"]');

        // Stand in for the Capacitor bridge the app injects, then reach the
        // page by an in-app (Inertia) visit so the page sees it on mount.
        $browser->script(<<<'JS'
            window.__handedKey = null;
            window.Capacitor = {
                isNativePlatform: () => true,
                nativePromise: async (plugin, method, options) => {
                    window.__handedKey = plugin + '.' + method + ':' + options.key;
                    return { registered: 3 };
                },
            };
        JS);

        $browser->click('a[href$="/settings/phone"]')
            ->waitFor('@use-on-iphone')
            ->click('@use-on-iphone')
            ->waitFor('@use-on-iphone-status')
            ->assertSeeIn('@use-on-iphone-status', '3 logins');

        expect($browser->script('return window.__handedKey')[0])->toBe("CorgiVault.saveKey:{$token}");
    });
});

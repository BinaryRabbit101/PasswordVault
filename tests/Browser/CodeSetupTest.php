<?php

use App\Models\Item;
use App\Models\User;
use Facebook\WebDriver\Chrome\ChromeDevToolsDriver;
use Laravel\Dusk\Browser;

const SETUP_URI = 'otpauth://totp/GitHub:jane%40example.com?secret=JBSWY3DPEHPK3PXP&issuer=GitHub';

/**
 * Pretend to be the Corgi Vault app: a fake Capacitor bridge that hands the
 * setup page a pending otpauth link (once), before the page's scripts run.
 */
function installFakeApp(Browser $browser, string $uri): string
{
    $source = 'window.__pending = '.json_encode($uri).';'
        .'window.Capacitor = { isNativePlatform: () => true, nativePromise: async (plugin, method) => {'
        .'  if (method === "takePendingCode") { const uri = window.__pending; window.__pending = null; return uri ? { uri } : {}; }'
        .'  if (method === "hasPendingCode") { return { pending: false }; }'
        .'  return {};'
        .'} };';

    $result = (new ChromeDevToolsDriver($browser->driver))
        ->execute('Page.addScriptToEvaluateOnNewDocument', ['source' => $source]);

    return $result['identifier'];
}

function removeFakeApp(Browser $browser, string $id): void
{
    (new ChromeDevToolsDriver($browser->driver))
        ->execute('Page.removeScriptToEvaluateOnNewDocument', ['identifier' => $id]);
}

test('tapping a matching login adds the code to it', function () {
    $user = User::factory()->create();
    $match = Item::factory()->login('jane@example.com', 'hunter2', 'https://github.com/login')
        ->create(['vault_id' => $user->personalVault()->id, 'name' => 'GitHub login']);
    Item::factory()->login('bob', 'pw', 'https://unrelated.example')
        ->create(['vault_id' => $user->personalVault()->id, 'name' => 'Unrelated']);

    $this->browse(function (Browser $browser) use ($user, $match) {
        $browser->loginAs($user)->visit('/vault');
        $script = installFakeApp($browser, SETUP_URI);

        try {
            $browser->visit('/vault/codes/setup')
                ->waitFor('@code-site')
                ->assertSeeIn('@code-site', 'GitHub')
                ->assertSeeIn('@code-account', 'jane@example.com')
                ->waitFor("[data-test=\"code-match\"][data-item-id=\"{$match->id}\"]")
                ->assertDontSee('Unrelated');

            expect($browser->driver->getCurrentURL())->not->toContain('JBSWY3DPEHPK3PXP');

            $browser->click("[data-test=\"code-match\"][data-item-id=\"{$match->id}\"]")
                ->waitForText('Item updated.');
        } finally {
            removeFakeApp($browser, $script);
        }

        expect($match->fresh()->totpSecret())->toBe('JBSWY3DPEHPK3PXP');
        expect($match->fresh()->loginPassword())->toBe('hunter2');
    });
});

test('replacing an existing code asks first and keeps the old one in history', function () {
    $user = User::factory()->create();
    $match = Item::factory()->login('jane', 'pw', 'https://github.com', 'MFRGGZDFMZTWQ2LK')
        ->create(['vault_id' => $user->personalVault()->id, 'name' => 'GitHub login']);

    $this->browse(function (Browser $browser) use ($user, $match) {
        $browser->loginAs($user)->visit('/vault');
        $script = installFakeApp($browser, SETUP_URI);

        try {
            $browser->visit('/vault/codes/setup')
                ->waitFor('@code-match')
                ->assertSeeIn('@code-match', 'has a code')
                ->click('@code-match')
                ->waitForDialog()
                ->dismissDialog()
                ->pause(300);

            expect($match->fresh()->totpSecret())->toBe('MFRGGZDFMZTWQ2LK');

            $browser->click('@code-match')
                ->waitForDialog()
                ->acceptDialog()
                ->waitForText('Item updated.');
        } finally {
            removeFakeApp($browser, $script);
        }

        $field = $match->fresh()->fields->firstWhere('type', 'totp');
        expect($field->value)->toBe('JBSWY3DPEHPK3PXP');
        expect($field->histories->pluck('value')->all())->toContain('MFRGGZDFMZTWQ2LK');
    });
});

test('New item opens a prefilled sheet that saves a login with the code', function () {
    $user = User::factory()->create();

    $this->browse(function (Browser $browser) use ($user) {
        $browser->loginAs($user)->visit('/vault');
        $script = installFakeApp($browser, SETUP_URI);

        try {
            $browser->visit('/vault/codes/setup')
                ->waitFor('@code-new')
                ->assertPresent('@code-no-match');

            $this->settle($browser)->click('@code-new')->waitFor('@item-name');
            $this->settle($browser);

            $browser->assertInputValue('@item-name', 'GitHub')
                ->assertInputValue('@field-0 @field-value', 'jane@example.com')
                ->click('@item-save')
                ->waitForText('Item added.');
        } finally {
            removeFakeApp($browser, $script);
        }

        $item = Item::query()->where('name', 'GitHub')->firstOrFail();
        expect($item->totpSecret())->toBe('JBSWY3DPEHPK3PXP');
        expect($item->username)->toBe('jane@example.com');
        expect($item->url)->toBeNull();
    });
});

test('an HOTP link is refused with a clear message', function () {
    $user = User::factory()->create();

    $this->browse(function (Browser $browser) use ($user) {
        $browser->loginAs($user)->visit('/vault');
        $script = installFakeApp($browser, 'otpauth://hotp/Site:me?secret=JBSWY3DPEHPK3PXP&counter=1');

        try {
            $browser->visit('/vault/codes/setup')
                ->waitFor('@code-message')
                ->assertSeeIn('@code-message', 'HOTP')
                ->assertMissing('@code-new');
        } finally {
            removeFakeApp($browser, $script);
        }
    });
});

test('with nothing pending the page says how to start, and fits a phone', function () {
    $user = User::factory()->create();

    $this->browse(function (Browser $browser) use ($user) {
        $this->emulateMobileViewport($browser);

        $browser->loginAs($user)
            ->visit('/vault/codes/setup')
            ->waitFor('@code-message')
            ->assertSeeIn('@code-message', 'Open a 2FA setup QR code or link on your iPhone and pick Corgi Vault')
            ->assertPresent('@code-back');

        $this->assertNoHorizontalOverflow($browser, 'The empty setup page');
    });
});

test('the match list fits a phone', function () {
    $user = User::factory()->create();
    Item::factory()->login('a-very-long-username-for-a-narrow-screen@example-long-domain.com', 'pw', 'https://github.com', 'MFRGGZDFMZTWQ2LK')
        ->create(['vault_id' => $user->personalVault()->id, 'name' => 'GitHub login with a rather long name indeed']);

    $this->browse(function (Browser $browser) use ($user) {
        $this->emulateMobileViewport($browser);
        $browser->loginAs($user)->visit('/vault');
        $script = installFakeApp($browser, SETUP_URI);

        try {
            $browser->visit('/vault/codes/setup')->waitFor('@code-match');
            $this->assertNoHorizontalOverflow($browser, 'The setup page');
        } finally {
            removeFakeApp($browser, $script);
        }
    });
});

<?php

use App\Models\Item;
use App\Models\User;
use App\Models\Vault;
use App\Support\Totp;

function autofillUser(string $char): array
{
    $user = User::factory()->create();
    $token = str_repeat($char, 48);
    $user->forceFill(['device_token' => $token])->save();

    return [$user, ['X-Api-Token' => $token]];
}

test('every autofill endpoint needs a valid device key', function (string $uri) {
    $this->getJson($uri)->assertUnauthorized()->assertJsonPath('message', 'Missing token.');
    $this->getJson($uri, ['X-Api-Token' => 'wrong'])->assertUnauthorized()->assertJsonPath('message', 'Invalid token.');
})->with([
    '/api/autofill/identities',
    '/api/autofill/search?url=https://example.com',
    '/api/autofill/items/1',
]);

test('the fill key does not unlock the autofill endpoints', function () {
    $user = User::factory()->create();
    $user->forceFill(['fill_token' => str_repeat('f', 48)])->save();

    $this->getJson('/api/autofill/identities', ['X-Api-Token' => str_repeat('f', 48)])->assertUnauthorized();
});

test('the older X-Device-Token header and Bearer still work', function () {
    [, $headers] = autofillUser('d');
    $token = $headers['X-Api-Token'];

    $this->getJson('/api/autofill/identities', ['X-Device-Token' => $token])->assertOk();
    $this->getJson('/api/autofill/identities', ['Authorization' => "Bearer {$token}"])->assertOk();
});

test('identities list logins without any password', function () {
    [$user, $headers] = autofillUser('a');

    Item::factory()->login(url: 'https://accounts.example.com/login', username: 'jane', password: 'hunter2', totp: 'JBSWY3DPEHPK3PXP')->create([
        'vault_id' => $user->personalVault()->id,
        'name' => 'Example',
    ]);

    $response = $this->getJson('/api/autofill/identities', $headers);

    $response->assertOk()
        ->assertHeader('Cache-Control', 'no-store, private')
        ->assertJsonCount(1, 'identities')
        ->assertJsonPath('identities.0.name', 'Example')
        ->assertJsonPath('identities.0.username', 'jane')
        ->assertJsonPath('identities.0.urls', ['https://accounts.example.com/login'])
        ->assertJsonPath('identities.0.domains', ['example.com'])
        ->assertJsonPath('identities.0.has_password', true)
        ->assertJsonPath('identities.0.has_totp', true)
        ->assertJsonMissingPath('identities.0.password');

    expect($response->getContent())->not->toContain('hunter2')->not->toContain('JBSWY3DPEHPK3PXP');
});

test('identities include shared vaults and never another account\'s items', function () {
    [$user, $headers] = autofillUser('b');
    $other = User::factory()->create();

    $shared = Vault::factory()->shared()->create(['created_by' => $other->id]);
    $shared->users()->attach([$user->id, $other->id]);

    Item::factory()->login(url: 'https://shared.test', password: 'p1')->create(['vault_id' => $shared->id, 'name' => 'Shared']);
    Item::factory()->login(url: 'https://private.test', password: 'p2')->create(['vault_id' => $other->personalVault()->id, 'name' => 'Private']);

    $this->getJson('/api/autofill/identities', $headers)
        ->assertOk()
        ->assertJsonCount(1, 'identities')
        ->assertJsonPath('identities.0.name', 'Shared');
});

test('search matches by registrable domain and returns no passwords', function () {
    [$user, $headers] = autofillUser('c');
    $vault = $user->personalVault()->id;

    Item::factory()->login(url: 'https://www.example.com', username: 'jane', password: 'hunter2')->create(['vault_id' => $vault, 'name' => 'Example']);
    Item::factory()->login(url: 'https://notexample.com', password: 'x')->create(['vault_id' => $vault, 'name' => 'Lookalike']);
    Item::factory()->login(url: 'https://other.test', password: 'y')->create(['vault_id' => $vault, 'name' => 'Other']);

    $response = $this->getJson('/api/autofill/search?url=https://login.example.com/session', $headers);

    $response->assertOk()
        ->assertJsonCount(1, 'matches')
        ->assertJsonPath('matches.0.name', 'Example')
        ->assertJsonPath('matches.0.username', 'jane')
        ->assertJsonMissingPath('matches.0.password');

    expect($response->getContent())->not->toContain('hunter2');

    $this->getJson('/api/autofill/search?domain[]=example.com&domain[]=other.test', $headers)
        ->assertOk()
        ->assertJsonCount(2, 'matches');

    $this->getJson('/api/autofill/search', $headers)->assertStatus(422);
});

test('search never returns another account\'s items', function () {
    [, $headers] = autofillUser('e');
    $other = User::factory()->create();

    Item::factory()->login(url: 'https://private.test', password: 'p')->create(['vault_id' => $other->personalVault()->id, 'name' => 'Private']);

    $this->getJson('/api/autofill/search?url=https://private.test', $headers)
        ->assertOk()
        ->assertJsonCount(0, 'matches');
});

test('one credential comes back with its password and current code', function () {
    [$user, $headers] = autofillUser('g');

    $item = Item::factory()->login(url: 'https://example.com', username: 'jane', password: 'hunter2', totp: 'JBSWY3DPEHPK3PXP')->create([
        'vault_id' => $user->personalVault()->id,
        'name' => 'Example',
    ]);

    $response = $this->getJson("/api/autofill/items/{$item->id}", $headers);

    $response->assertOk()
        ->assertHeader('Cache-Control', 'no-store, private')
        ->assertJsonPath('id', $item->id)
        ->assertJsonPath('username', 'jane')
        ->assertJsonPath('password', 'hunter2');

    expect($response->json('totp'))->toBeIn([Totp::code('JBSWY3DPEHPK3PXP'), Totp::code('JBSWY3DPEHPK3PXP', time() - 1)])
        ->and($response->json('totp_expires_in'))->toBeGreaterThan(0)->toBeLessThanOrEqual(30);
});

test('another account\'s credential is not found', function () {
    [, $headers] = autofillUser('h');
    $other = User::factory()->create();

    $item = Item::factory()->login(url: 'https://private.test', password: 'secret')->create(['vault_id' => $other->personalVault()->id]);

    $this->getJson("/api/autofill/items/{$item->id}", $headers)
        ->assertNotFound()
        ->assertDontSee('secret');
});

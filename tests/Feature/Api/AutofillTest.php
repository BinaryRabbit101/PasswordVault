<?php

use App\Models\Folder;
use App\Models\Item;
use App\Models\User;
use App\Models\Vault;
use App\Notifications\SharedItemChangedNotification;
use App\Support\Totp;
use Illuminate\Support\Facades\Notification;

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

test('the edit screen gets every field, for members only', function () {
    [$user, $headers] = autofillUser('i');
    $item = Item::factory()->login(url: 'https://example.com', username: 'jane', password: 'hunter2')->create(['vault_id' => $user->personalVault()->id]);

    $this->getJson("/api/autofill/items/{$item->id}/edit")->assertUnauthorized();
    $this->getJson("/api/autofill/items/{$item->id}/edit", $headers)
        ->assertOk()
        ->assertHeader('Cache-Control', 'no-store, private')
        ->assertJsonCount(3, 'fields')
        ->assertJsonPath('fields.1.value', 'hunter2');

    [, $otherHeaders] = autofillUser('j');
    $this->getJson("/api/autofill/items/{$item->id}/edit", $otherHeaders)->assertNotFound();
    $this->putJson("/api/autofill/items/{$item->id}", ['name' => 'Stolen'], $otherHeaders)->assertNotFound();
    $this->putJson("/api/autofill/items/{$item->id}", ['name' => 'Stolen'])->assertUnauthorized();
    expect($item->fresh()->name)->not->toBe('Stolen');
});

test('saving an edit changes only what was sent and keeps history', function () {
    [$user, $headers] = autofillUser('k');
    $vault = $user->personalVault();
    $folder = Folder::create(['vault_id' => $vault->id, 'name' => 'Work']);
    $item = Item::factory()->login(url: 'https://example.com', username: 'jane', password: 'hunter2', notes: 'keep me')->create([
        'vault_id' => $vault->id, 'name' => 'Example', 'folder_id' => $folder->id, 'favorite' => true,
    ]);
    $field = $item->fields()->where('type', 'password')->firstOrFail();
    $username = $item->fields()->where('label', 'Username')->firstOrFail();

    $this->putJson("/api/autofill/items/{$item->id}", [
        'name' => 'Renamed',
        'fields' => [['id' => $field->id, 'value' => 'newpass'], ['id' => $username->id, 'value' => 'janet']],
    ], $headers)
        ->assertOk()
        ->assertJsonPath('name', 'Renamed')
        ->assertJsonPath('username', 'janet')
        ->assertJsonMissingPath('password');

    $item = $item->fresh();
    expect($item->loginPassword())->toBe('newpass')
        ->and($item->username)->toBe('janet')
        ->and($item->folder_id)->toBe($folder->id)
        ->and($item->favorite)->toBeTrue()
        ->and($item->fields()->count())->toBe(4)
        ->and($field->fresh()->histories()->first()->value)->toBe('hunter2');
});

test('a bad edit is refused and changes nothing', function () {
    [$user, $headers] = autofillUser('l');
    $vault = $user->personalVault()->id;
    $item = Item::factory()->login(username: 'jane', password: 'p', totp: 'JBSWY3DPEHPK3PXP')->create(['vault_id' => $vault, 'name' => 'One']);
    $other = Item::factory()->login(username: 'jane', password: 'q')->create(['vault_id' => $vault, 'name' => 'Two']);
    $uri = "/api/autofill/items/{$item->id}";
    $totp = $item->fields()->where('type', 'totp')->firstOrFail();

    $this->putJson($uri, ['name' => ''], $headers)->assertUnprocessable();
    $this->putJson($uri, ['fields' => [['id' => $other->fields()->firstOrFail()->id, 'value' => 'x']]], $headers)->assertUnprocessable();
    $this->putJson($uri, ['fields' => [['id' => $totp->id, 'value' => 'not base32!']]], $headers)->assertUnprocessable();
    $this->putJson($uri, ['name' => 'Two'], $headers)->assertUnprocessable()->assertJsonPath('message', 'An identical item already exists in this vault.');

    expect($item->fresh()->name)->toBe('One')->and($item->fresh()->totpSecret())->toBe('JBSWY3DPEHPK3PXP');
});

test('editing a shared login tells the other members', function () {
    Notification::fake();
    [$user, $headers] = autofillUser('m');
    $other = User::factory()->create();
    $shared = Vault::factory()->shared()->create(['created_by' => $user->id]);
    $shared->users()->attach([$user->id, $other->id]);
    $item = Item::factory()->login(username: 'jane', password: 'p')->create(['vault_id' => $shared->id]);

    $this->putJson("/api/autofill/items/{$item->id}", ['name' => 'Renamed'], $headers)->assertOk();

    Notification::assertSentTo($other, SharedItemChangedNotification::class);
    Notification::assertNotSentTo($user, SharedItemChangedNotification::class);
});

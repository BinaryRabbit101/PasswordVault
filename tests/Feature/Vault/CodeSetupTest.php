<?php

use App\Models\Item;
use App\Models\User;

test('the setup page and matches need a sign-in', function () {
    $this->get('/vault/codes/setup')->assertRedirect('/login');
    $this->getJson('/vault/codes/matches?domain[]=example.com')->assertUnauthorized();
});

test('matches lists logins sharing the site, never secrets', function () {
    $user = User::factory()->create();
    $vault = $user->personalVault();

    Item::factory()->login('jane', 'hunter2', 'https://accounts.github.com/login', 'JBSWY3DPEHPK3PXP')
        ->create(['vault_id' => $vault->id, 'name' => 'Work GitHub']);
    Item::factory()->login('jane', 'hunter2', 'https://other.example')->create(['vault_id' => $vault->id, 'name' => 'Other']);
    Item::factory()->login('jane', 'pw', 'https://nothing.example')->create(['vault_id' => $vault->id, 'name' => 'Mastodon']);

    $response = $this->actingAs($user)->getJson('/vault/codes/matches?domain[]=github.com&name=mastodon')->assertOk();

    expect(collect($response->json('matches'))->pluck('name')->all())->toBe(['Mastodon', 'Work GitHub']);
    expect(collect($response->json('matches'))->firstWhere('name', 'Work GitHub')['has_totp'])->toBeTrue();
    expect($response->getContent())->not->toContain('JBSWY3DPEHPK3PXP')->not->toContain('hunter2');
});

test('matches never shows another user\'s items', function () {
    $user = User::factory()->create();
    $other = User::factory()->create();

    Item::factory()->login('x', 'y', 'https://github.com')->create(['vault_id' => $other->personalVault()->id, 'name' => 'Theirs']);

    $this->actingAs($user)->getJson('/vault/codes/matches?domain[]=github.com&name=theirs')
        ->assertOk()->assertJsonCount(0, 'matches');
});

test('a code cannot be saved into another users item', function () {
    $user = User::factory()->create();
    $other = User::factory()->create();
    $item = Item::factory()->login('x', 'y', 'https://github.com')->create(['vault_id' => $other->personalVault()->id]);

    $this->actingAs($user)->put("/items/{$item->id}", [
        'name' => 'Hijack',
        'fields' => [['label' => 'One-time code', 'type' => 'totp', 'value' => 'JBSWY3DPEHPK3PXP']],
    ])->assertForbidden();

    expect($item->fresh()->totpSecret())->toBeNull();
});

test('an issuer without a dot matches the front of a login\'s domain', function () {
    $user = User::factory()->create();
    Item::factory()->login('jane', 'pw', 'https://login.github.com')->create(['vault_id' => $user->personalVault()->id, 'name' => 'Code host']);

    $this->actingAs($user)->getJson('/vault/codes/matches?name=GitHub')
        ->assertOk()->assertJsonPath('matches.0.name', 'Code host');
});

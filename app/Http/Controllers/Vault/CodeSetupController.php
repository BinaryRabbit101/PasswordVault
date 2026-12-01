<?php

namespace App\Http\Controllers\Vault;

use App\Http\Controllers\Controller;
use App\Models\Item;
use App\Models\Vault;
use App\Support\Domain;
use App\Support\FieldRoles;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Inertia\Inertia;
use Inertia\Response;

/**
 * "Set up codes in" (docs/ios-app.md): the app opens a 2FA setup link and the
 * owner picks which login gets the code. The code itself never reaches this
 * controller as a URL: the page gets it from the app's bridge and saves it
 * through the ordinary item update / create calls.
 */
class CodeSetupController extends Controller
{
    public function show(Request $request): Response
    {
        $vaults = Vault::forUser($request->user())->orderBy('type')->orderBy('name')->get();

        return Inertia::render('vault/CodeSetup', [
            'vaults' => $vaults->map(fn (Vault $vault) => [
                'id' => $vault->id,
                'name' => $vault->name,
                'type' => $vault->type,
            ]),
        ]);
    }

    /**
     * Logins that share a registrable domain with ?domain[]= (the same match
     * the AutoFill search uses), or whose name is ?name=. No secrets.
     */
    public function matches(Request $request): JsonResponse
    {
        $needles = collect((array) $request->query('domain', []))
            ->filter(fn ($value) => is_string($value))
            ->map(fn (string $value) => Domain::fromUrl($value))
            ->filter()
            ->unique()
            ->values();

        $name = $request->query('name');
        $name = is_string($name) ? mb_strtolower(trim($name)) : '';
        // "GitHub" also means github.com: an issuer without a dot matches the
        // front of a login's registrable domain.
        $slug = preg_replace('/[^a-z0-9]/', '', $name) ?? '';

        $items = Item::query()
            ->whereIn('vault_id', Vault::forUser($request->user())->select('id'))
            ->with(['fields', 'folder:id,name'])
            ->orderBy('name')
            ->get()
            ->filter(function (Item $item) use ($needles, $name, $slug) {
                $domains = collect(FieldRoles::urls($item->fields))
                    ->map(fn (string $url) => Domain::fromUrl($url))
                    ->filter();

                return $domains->intersect($needles)->isNotEmpty()
                    || ($name !== '' && mb_strtolower($item->name) === $name)
                    || ($slug !== '' && $domains->contains(fn (string $domain) => strtok($domain, '.') === $slug));
            })
            ->take(50)
            ->map(fn (Item $item) => [
                'id' => $item->id,
                'vault_id' => $item->vault_id,
                'name' => $item->name,
                'username' => $item->username,
                'folder' => $item->folder?->name,
                'favorite' => $item->favorite,
                'has_totp' => $item->totpSecret() !== null,
            ])
            ->values();

        return response()->json(['matches' => $items])->header('Cache-Control', 'no-store, private');
    }
}

<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\Item;
use App\Models\User;
use App\Models\Vault;
use App\Support\Domain;
use App\Support\FieldRoles;
use App\Support\Totp;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

/**
 * The Corgi Vault AutoFill extension's three calls (docs/ios-app.md). Every
 * call is scoped to the key owner's vaults. Only `show` ever returns a
 * password; the list and search feed iOS's identity store and the picker.
 */
class AutofillController extends Controller
{
    /** Every login the key owner can see: name, username, sites. No secrets. */
    public function identities(Request $request): JsonResponse
    {
        $items = $this->visibleItems($this->owner($request))
            ->with('fields')
            ->orderBy('name')
            ->get()
            ->filter(fn (Item $item) => $item->loginPassword() !== null || $item->totpSecret() !== null);

        return $this->json(['identities' => $items->map(fn (Item $item) => $this->identity($item))->values()]);
    }

    /** Logins whose website shares a registrable domain with ?url= / ?domain= (repeatable). */
    public function search(Request $request): JsonResponse
    {
        $needles = collect(array_merge(
            (array) $request->query('url', []),
            (array) $request->query('domain', []),
        ))
            ->filter(fn ($value) => is_string($value))
            ->map(fn (string $value) => Domain::fromUrl($value))
            ->filter()
            ->unique()
            ->values();

        if ($needles->isEmpty()) {
            return response()->json(['message' => 'Pass ?url= or ?domain= to search.'], 422);
        }

        $items = $this->visibleItems($this->owner($request))
            ->where(function (Builder $query) use ($needles) {
                foreach ($needles as $needle) {
                    $query->orWhere('urls', 'like', '%'.$needle.'%');
                }
            })
            ->with('fields')
            ->orderBy('name')
            ->limit(50)
            ->get()
            ->filter(fn (Item $item) => array_intersect($this->domains($item), $needles->all()) !== []);

        return $this->json(['matches' => $items->map(fn (Item $item) => $this->identity($item))->values()]);
    }

    /** One login, live: username + password (+ the current one-time code). */
    public function show(Request $request, int $item): JsonResponse
    {
        $found = $this->visibleItems($this->owner($request))->with('fields')->find($item);

        if (! $found instanceof Item) {
            return response()->json(['message' => 'Not found.'], 404);
        }

        $secret = $found->totpSecret();
        $code = $secret !== null ? Totp::code($secret) : null;

        return $this->json([
            'id' => $found->id,
            'name' => $found->name,
            'username' => $found->username,
            'password' => $found->loginPassword(),
            'totp' => $code,
            'totp_expires_in' => $code !== null ? 30 - (time() % 30) : null,
        ]);
    }

    private function owner(Request $request): User
    {
        $user = $request->user();
        abort_unless($user instanceof User, 401);

        return $user;
    }

    /**
     * @return Builder<Item>
     */
    private function visibleItems(User $user): Builder
    {
        return Item::query()->whereIn('vault_id', Vault::forUser($user)->select('id'));
    }

    /**
     * @return array{id: int, name: string, username: string|null, urls: list<string>, domains: list<string>, has_password: bool, has_totp: bool}
     */
    private function identity(Item $item): array
    {
        return [
            'id' => $item->id,
            'name' => $item->name,
            'username' => $item->username,
            'urls' => FieldRoles::urls($item->fields),
            'domains' => $this->domains($item),
            'has_password' => $item->loginPassword() !== null,
            'has_totp' => $item->totpSecret() !== null,
        ];
    }

    /**
     * @return list<string>
     */
    private function domains(Item $item): array
    {
        return array_values(array_unique(array_filter(array_map(
            fn (string $url) => Domain::fromUrl($url),
            FieldRoles::urls($item->fields),
        ))));
    }

    /**
     * @param  array<string, mixed>  $data
     */
    private function json(array $data): JsonResponse
    {
        return response()->json($data)->header('Cache-Control', 'no-store, private');
    }
}

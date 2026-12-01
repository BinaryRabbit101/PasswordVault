<?php

namespace App\Http\Middleware;

use App\Models\User;
use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

/**
 * Per-device key auth for the iPhone app's AutoFill extension (docs/ios-app.md).
 *
 * Estate standard: `X-Api-Token`, then `Authorization: Bearer`. `X-Device-Token`
 * is still read so the owner's existing Shortcut keeps working until he
 * re-points it. Only the device key unlocks these endpoints — the fill key is
 * Origin-scoped and stays on /api/lookup.
 */
class AuthenticateApiToken
{
    public function handle(Request $request, Closure $next): Response
    {
        $token = self::tokenFrom($request);

        if ($token === null) {
            return response()->json(['message' => 'Missing token.'], 401);
        }

        $user = User::query()->where('device_token', $token)->first();

        if (! $user) {
            return response()->json(['message' => 'Invalid token.'], 401);
        }

        $request->setUserResolver(fn () => $user);

        return $next($request);
    }

    public static function tokenFrom(Request $request): ?string
    {
        foreach ([
            $request->header('X-Api-Token'),
            $request->header('X-Device-Token'),
            $request->bearerToken(),
        ] as $candidate) {
            if (is_string($candidate) && trim($candidate) !== '') {
                return trim($candidate);
            }
        }

        return null;
    }
}

<?php

use App\Http\Controllers\Api\AutofillController;
use App\Http\Controllers\Api\LookupController;
use App\Http\Middleware\AuthenticateApiToken;
use Illuminate\Support\Facades\Route;

// Token-authenticated lookup for the iOS Shortcut / widget (see docs/ios-shortcut.md).
Route::get('lookup', LookupController::class)
    ->middleware('throttle:30,1')
    ->name('api.lookup');

// The Corgi Vault iPhone app's AutoFill extension (see docs/ios-app.md).
Route::prefix('autofill')
    ->middleware([AuthenticateApiToken::class, 'throttle:60,1'])
    ->name('api.autofill.')
    ->group(function () {
        Route::get('identities', [AutofillController::class, 'identities'])->name('identities');
        Route::get('search', [AutofillController::class, 'search'])->name('search');
        Route::get('items/{item}', [AutofillController::class, 'show'])->whereNumber('item')->name('show');
        Route::get('items/{item}/edit', [AutofillController::class, 'edit'])->whereNumber('item')->name('edit');
        Route::put('items/{item}', [AutofillController::class, 'update'])->whereNumber('item')->name('update');
    });

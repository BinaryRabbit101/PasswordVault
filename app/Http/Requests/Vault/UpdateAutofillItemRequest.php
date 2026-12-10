<?php

namespace App\Http\Requests\Vault;

use Illuminate\Foundation\Http\FormRequest;

/**
 * An edit from the iPhone AutoFill picker: the name and/or new values for
 * fields the item already has. Anything not sent is left alone.
 */
class UpdateAutofillItemRequest extends FormRequest
{
    public function authorize(): bool
    {
        return true;
    }

    /**
     * @return array<string, mixed>
     */
    public function rules(): array
    {
        return [
            'name' => ['sometimes', 'required', 'string', 'max:255'],
            'fields' => ['sometimes', 'array', 'max:100'],
            'fields.*.id' => ['required', 'integer', 'distinct'],
            'fields.*.value' => ['present', 'nullable', 'string', 'max:20000'],
        ];
    }
}

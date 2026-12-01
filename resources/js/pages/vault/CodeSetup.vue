<script setup lang="ts">
import { Head, Link, router } from '@inertiajs/vue3';
import { ChevronRight, Plus, ShieldCheck } from '@lucide/vue';
import { onMounted, ref } from 'vue';
import { toast } from 'vue-sonner';
import ItemSheet from '@/components/vault/ItemSheet.vue';
import { takePendingCode } from '@/lib/nativeApp';
import { domainGuesses, isNonStandard, parseOtpauth } from '@/lib/otpauth';
import type { OtpSetup } from '@/lib/otpauth';
import { secrets, update } from '@/routes/items';
import { index as vaultIndex } from '@/routes/vault';
import { matches } from '@/routes/vault/codes';
import type { ItemField, ItemSecrets, VaultSummary } from '@/types/vault';

interface Match {
    id: number;
    vault_id: number;
    name: string;
    username: string | null;
    folder: string | null;
    favorite: boolean;
    has_totp: boolean;
}

defineProps<{
    vaults: VaultSummary[];
}>();

defineOptions({
    layout: {
        breadcrumbs: [{ title: 'Vault', href: vaultIndex() }],
    },
});

const loading = ref(true);
const message = ref<string | null>(null);
const setup = ref<OtpSetup | null>(null);
const found = ref<Match[]>([]);
const websiteGuess = ref<string | null>(null);
const saving = ref(false);
const sheetOpen = ref(false);
const prefill = ref<{ name: string; fields: ItemField[] } | null>(null);

const EMPTY =
    'Open a 2FA setup QR code or link on your iPhone and pick Corgi Vault.';

onMounted(async () => {
    try {
        const uri = await takePendingCode();

        if (uri === null) {
            message.value = EMPTY;

            return;
        }

        const parsed = parseOtpauth(uri);

        if (!parsed.ok) {
            message.value = parsed.message;

            return;
        }

        setup.value = parsed.setup;

        const domains = domainGuesses(uri, parsed.setup);
        websiteGuess.value = domains[0] ? `https://${domains[0]}` : null;

        const query = new URLSearchParams();
        domains.forEach((domain) => query.append('domain[]', domain));
        query.set('name', parsed.setup.issuer);

        const response = await fetch(matches.url() + '?' + query.toString(), {
            headers: { Accept: 'application/json' },
            credentials: 'same-origin',
        });

        found.value = response.ok
            ? ((await response.json()) as { matches: Match[] }).matches
            : [];
    } catch {
        message.value = EMPTY;
    } finally {
        loading.value = false;
    }
});

const addTo = async (match: Match) => {
    if (!setup.value || saving.value) {
        return;
    }

    if (
        match.has_totp &&
        !window.confirm(
            `${match.name} already has a one-time code. Replace it? The old one stays in its history.`,
        )
    ) {
        return;
    }

    saving.value = true;

    try {
        const response = await fetch(secrets.url(match.id), {
            headers: { Accept: 'application/json' },
            credentials: 'same-origin',
        });

        if (!response.ok) {
            throw new Error('load');
        }

        const fields: ItemField[] = ((await response.json()) as ItemSecrets)
            .fields;
        const existing = fields.find((field) => field.type === 'totp');

        if (existing) {
            existing.value = setup.value.secret;
        } else {
            fields.push({
                label: 'One-time code',
                type: 'totp',
                autofill: null,
                value: setup.value.secret,
            });
        }

        router.put(
            update.url(match.id),
            {
                vault_id: match.vault_id,
                name: match.name,
                favorite: match.favorite,
                folder: match.folder ?? '',
                fields: fields.map((field) => ({
                    id: field.id,
                    label: field.label,
                    type: field.type,
                    autofill: field.autofill,
                    value: field.value,
                })),
            },
            {
                onError: () => toast.error("Couldn't save the code."),
                onFinish: () => {
                    saving.value = false;
                },
            },
        );
    } catch {
        saving.value = false;
        toast.error("Couldn't save the code.");
    }
};

const startNew = () => {
    if (!setup.value) {
        return;
    }

    const fields: ItemField[] = [];

    if (setup.value.account) {
        fields.push({
            label: 'Username',
            type: 'text',
            autofill: null,
            value: setup.value.account,
        });
    }

    if (websiteGuess.value) {
        fields.push({
            label: 'Website',
            type: 'url',
            autofill: null,
            value: websiteGuess.value,
        });
    }

    fields.push({
        label: 'One-time code',
        type: 'totp',
        autofill: null,
        value: setup.value.secret,
    });

    prefill.value = {
        name: setup.value.issuer || setup.value.account || 'New item',
        fields,
    };
    sheetOpen.value = true;
};
</script>

<template>
    <Head title="Set up codes" />

    <div class="mx-auto flex w-full max-w-2xl flex-1 flex-col gap-4 p-4">
        <p
            v-if="loading"
            class="py-16 text-center text-muted-foreground"
            data-test="code-loading"
        >
            Reading the code…
        </p>

        <div
            v-else-if="message"
            class="flex flex-col items-center gap-3 py-16 text-center"
        >
            <ShieldCheck class="size-8 text-muted-foreground" />
            <p class="text-muted-foreground" data-test="code-message">
                {{ message }}
            </p>
            <Link
                :href="vaultIndex()"
                class="text-sm font-medium underline underline-offset-4"
                data-test="code-back"
            >
                Back to the vault
            </Link>
        </div>

        <template v-else-if="setup">
            <div class="px-2">
                <h1 class="text-lg font-semibold">Add a one-time code</h1>
                <p class="mt-1 truncate text-sm" data-test="code-site">
                    {{ setup.issuer || 'Unknown site' }}
                </p>
                <p
                    v-if="setup.account"
                    class="truncate text-sm text-muted-foreground"
                    data-test="code-account"
                >
                    {{ setup.account }}
                </p>
                <p
                    v-if="isNonStandard(setup)"
                    class="mt-2 text-sm text-amber-600 dark:text-amber-400"
                    data-test="code-nonstandard"
                >
                    This site uses unusual settings, so codes may not match.
                </p>
            </div>

            <section v-if="found.length > 0">
                <h2 class="mb-1 px-2 text-sm font-medium text-muted-foreground">
                    Add it to
                </h2>
                <button
                    v-for="match in found"
                    :key="match.id"
                    type="button"
                    class="flex w-full items-center gap-3 rounded-lg px-2 py-3 text-left transition-colors hover:bg-accent disabled:opacity-60"
                    data-test="code-match"
                    :data-item-id="match.id"
                    :disabled="saving"
                    @click="addTo(match)"
                >
                    <span class="min-w-0 flex-1">
                        <span class="block truncate font-medium">{{
                            match.name
                        }}</span>
                        <span
                            class="block truncate text-sm text-muted-foreground"
                        >
                            {{ match.username ?? 'No username'
                            }}{{ match.has_totp ? ' · has a code' : '' }}
                        </span>
                    </span>
                    <ChevronRight class="size-4 text-muted-foreground" />
                </button>
            </section>

            <p
                v-else
                class="px-2 text-sm text-muted-foreground"
                data-test="code-no-match"
            >
                No logins in your vault match this site.
            </p>

            <button
                type="button"
                class="flex w-full items-center gap-3 rounded-lg px-2 py-3 text-left transition-colors hover:bg-accent"
                data-test="code-new"
                @click="startNew"
            >
                <span
                    class="flex size-10 shrink-0 items-center justify-center rounded-lg bg-primary/10 text-primary"
                >
                    <Plus class="size-5" />
                </span>
                <span class="font-medium">New item</span>
            </button>
        </template>

        <ItemSheet
            v-model:open="sheetOpen"
            :item="null"
            :vaults="vaults"
            :clipboard-clear-seconds="30"
            :prefill="prefill"
        />
    </div>
</template>

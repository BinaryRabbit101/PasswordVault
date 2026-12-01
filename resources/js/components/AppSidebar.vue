<script setup lang="ts">
import { Link, router } from '@inertiajs/vue3';
import { ArrowDownUp, KeyRound } from '@lucide/vue';
import { onUnmounted } from 'vue';
import AppLogo from '@/components/AppLogo.vue';
import NavFooter from '@/components/NavFooter.vue';
import NavMain from '@/components/NavMain.vue';
import NavUser from '@/components/NavUser.vue';
import {
    Sidebar,
    SidebarContent,
    SidebarFooter,
    SidebarHeader,
    SidebarMenu,
    SidebarMenuButton,
    SidebarMenuItem,
    useSidebar,
} from '@/components/ui/sidebar';
import { index as vaultIndex } from '@/routes/vault';
import { create as importCreate } from '@/routes/vault/import';
import type { NavItem } from '@/types';

const mainNavItems: NavItem[] = [
    {
        title: 'Vault',
        href: vaultIndex(),
        icon: KeyRound,
    },
    {
        title: 'Import & export',
        href: importCreate(),
        icon: ArrowDownUp,
    },
];

const footerNavItems: NavItem[] = [];

// On a phone the sidebar is a sheet over the page: close it once a link in it
// (Vault, Settings, Import & export…) has navigated.
const { setOpenMobile } = useSidebar();
const stopListening = router.on('navigate', () => setOpenMobile(false));
onUnmounted(stopListening);
</script>

<template>
    <Sidebar collapsible="icon" variant="inset">
        <SidebarHeader>
            <SidebarMenu>
                <SidebarMenuItem>
                    <SidebarMenuButton size="lg" as-child>
                        <Link :href="vaultIndex()">
                            <AppLogo />
                        </Link>
                    </SidebarMenuButton>
                </SidebarMenuItem>
            </SidebarMenu>
        </SidebarHeader>

        <SidebarContent>
            <NavMain :items="mainNavItems" />
        </SidebarContent>

        <SidebarFooter>
            <NavFooter :items="footerNavItems" />
            <NavUser />
        </SidebarFooter>
    </Sidebar>
    <slot />
</template>

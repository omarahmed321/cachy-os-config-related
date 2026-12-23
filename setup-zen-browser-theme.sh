#!/usr/bin/env bash
#===============================================================================
#   Original Glassy / Transparent & Borderless Zen Browser Theme
#   Part of: CachyOS + HyDE System Restorer
#   Repo:    https://github.com/omarahmed321/cachy-os-config-related
#===============================================================================

GREEN='\033[0;32m'
CYAN='\033[0;36m'
YELLOW='\033[1;33m'
BOLD='\033[1m'
NC='\033[0m'

echo -e "${CYAN}${BOLD}"
cat << "EOF"
  ==============================================================
    Glassy / Transparent & Borderless Zen Browser Theme Setup
  ==============================================================
EOF
echo -e "${NC}"

echo -e "${CYAN}[+] Configuring Glassy/Transparent & Borderless Zen Browser UI...${NC}"

# Pre-seed default Zen Browser profiles if none exist in ~/.config/zen or ~/.zen
if [ ! -d "$HOME/.config/zen" ] && [ ! -d "$HOME/.zen" ]; then
    mkdir -p "$HOME/.config/zen"
fi
if [ -d "$HOME/.config/zen" ] && [ ! -f "$HOME/.config/zen/profiles.ini" ] && [ ! -f "$HOME/.zen/profiles.ini" ]; then
    echo -e "${CYAN}Pre-seeding Zen Browser profiles.ini and default profile directories...${NC}"
    cat << 'EOF_INI' > "$HOME/.config/zen/profiles.ini"
[Profile1]
Name=Default Profile
IsRelative=1
Path=081dvyif.Default Profile
Default=1

[Profile0]
Name=Default (release)
IsRelative=1
Path=l1u1cimb.Default (release)

[General]
StartWithLastProfile=1
Version=2

[Install15B76BAA26BA15E7]
Default=l1u1cimb.Default (release)
Locked=1
EOF_INI
    mkdir -p "$HOME/.config/zen/081dvyif.Default Profile"
    mkdir -p "$HOME/.config/zen/l1u1cimb.Default (release)"
fi

ZEN_PROFILES=()
for base in "$HOME/.config/zen" "$HOME/.zen"; do
    [ -d "$base" ] || continue
    while IFS= read -r -d '' dir; do
        bname="$(basename "$dir")"
        [ "$bname" = "Profile Groups" ] && continue
        [ "$bname" = "firefox-mpris" ] && continue
        [ "$bname" = "Crash Reports" ] && continue
        [ "$bname" = "Pending Pings" ] && continue
        if [ -f "$dir/prefs.js" ] || [[ "$bname" == *Default* ]] || [[ "$bname" == *release* ]]; then
            ZEN_PROFILES+=("$dir")
        fi
    done < <(find "$base" -mindepth 1 -maxdepth 1 -type d -print0 2>/dev/null)
done

set_pref_in_file() {
    local file="$1" key="$2" val="$3"
    [ -f "$file" ] || return 0
    if grep -q "\"${key}\"" "$file"; then
        sed -i "s|user_pref(\"${key}\",.*|user_pref(\"${key}\", ${val});|" "$file"
    else
        echo "user_pref(\"${key}\", ${val});" >> "$file"
    fi
}

if [ ${#ZEN_PROFILES[@]} -gt 0 ]; then
    for profile in "${ZEN_PROFILES[@]}"; do
        echo -e "Configuring Zen Browser profile: ${CYAN}$(basename "$profile")${NC}"
        mkdir -p "$profile/chrome"

        # 0. Remove legacy/broken Hide Toolbar mod (causes severe sidebar transition lag & margin glitches)
        if [ -d "$profile/chrome/zen-themes/e34745fd-2b7f-4c16-b03a-6e29e5c3f20a" ]; then
            rm -rf "$profile/chrome/zen-themes/e34745fd-2b7f-4c16-b03a-6e29e5c3f20a"
        fi
        if [ -f "$profile/chrome/zen-themes.css" ] && grep -qE "Hide Toolbar|mod\.devdinc\.hide-navbar" "$profile/chrome/zen-themes.css" 2>/dev/null; then
            cat << 'ZENCLEANMODS' > "$profile/chrome/zen-themes.css"
/* Zen Mods cleaned by setup-zen-browser-theme.sh */
ZENCLEANMODS
        fi

        # 1. Write userChrome.css (Neutral Dark Charcoal #141619 Shell + Smooth Native Compact Animations)
        cat << 'ZENCHROME' > "$profile/chrome/userChrome.css"
/*
 * Zen Browser - Glassy UI Chrome & Clean Web Content Viewport (Zen 1.25+ compatible)
 */

/* Window, Topbar & Sidebar Shell — Seamless Neutral Dark Charcoal (#141619) */
:root,
#zen-browser-background,
#zen-toolbar-background,
.zen-browser-generic-background,
.zen-toolbar-background {
    --zen-main-browser-background: #141619 !important;
    --zen-main-browser-background-old: #141619 !important;
    --zen-main-browser-background-toolbar: #141619 !important;
    --zen-main-browser-background-toolbar-old: #141619 !important;
    --zen-navigator-toolbox-background: transparent !important;
    --zen-themed-toolbar-bg: #141619 !important;
    --zen-themed-toolbar-bg-transparent: #141619 !important;
    --zen-compact-mode-toolbar-background: #141619 !important;
    --zen-compact-mode-toolbar-acrylic-background: rgba(20, 22, 25, 0.94) !important;
    --zen-primary-color: #141619 !important;
    --zen-colors-primary: #141619 !important;
    --zen-colors-secondary: #1b1e22 !important;
    --zen-colors-tertiary: #141619 !important;
    --lwt-accent-color: #141619 !important;
    --toolbar-bgcolor: #141619 !important;
    --toolbox-bgcolor: #141619 !important;
    --toolbox-bgcolor-inactive: #141619 !important;
}

/* Override Zen 1.25+ inline gradient & acrylic blur pseudo-layers (prevents sidebar lag + navy tint) */
#zen-main-app-wrapper::before,
#zen-main-app-wrapper::after,
#zen-browser-background,
#zen-browser-background::before,
#zen-browser-background::after,
#zen-toolbar-background,
#zen-toolbar-background::before,
#zen-toolbar-background::after,
.zen-browser-generic-background,
.zen-browser-generic-background::before,
.zen-browser-generic-background::after,
.zen-toolbar-background,
.zen-toolbar-background::before,
.zen-toolbar-background::after {
    background: #141619 !important;
    background-color: #141619 !important;
    background-image: none !important;
    backdrop-filter: none !important;
}

.zen-browser-grain {
    display: none !important;
}

:root,
body,
#main-window,
#zen-main-app-wrapper {
    background-color: #141619 !important;
    background: #141619 !important;
    background-image: none !important;
    border: none !important;
    box-shadow: none !important;
    outline: none !important;
}

/* Keep chrome containers transparent over #zen-browser-background / .zen-toolbar-background
   so normal mode & floating compact mode stay seamless with zero boxy edges or color seams */
#browser,
#zen-appcontent-wrapper,
#zen-tabbox-wrapper,
#navigator-toolbox,
#navigator-toolbox-background,
#nav-bar,
#titlebar,
#TabsToolbar,
#zen-appcontent-navbar-wrapper,
#zen-appcontent-navbar-container,
#zen-sidebar-top-buttons,
#zen-sidebar-web-panel-wrapper {
    background-color: transparent !important;
    background: transparent !important;
    background-image: none !important;
    border: none !important;
    box-shadow: none !important;
    outline: none !important;
}

/* Remove default splitters, borders and status boxes */
#zen-sidebar-splitter,
#appcontent-splitter {
    display: none !important;
    width: 0 !important;
    visibility: collapse !important;
}

#statuspanel,
#browser-bottombox {
    display: none !important;
    visibility: collapse !important;
}

/* Web Content Container (Keeps light & dark sites rendering normally) */
#appcontent,
#tabbrowser-tabpanels,
.browserSidebarContainer,
#content-deck,
#tabbrowser-deck {
    background-color: transparent !important;
    border: none !important;
    box-shadow: none !important;
}

/* Rounded frame for web content area */
#appcontent {
    border-radius: 6px !important;
}

/* Calm dark-green selection in URL bar & all UI inputs (no bright neon highlight) */
::selection,
#urlbar-input::selection,
#urlbar input::selection,
input::selection,
textarea::selection {
    background-color: #426B3A !important;
    color: #D5FFCC !important;
}
ZENCHROME

        # 2. Write userContent.css
        cat << 'ZENCONTENT' > "$profile/chrome/userContent.css"
/*
 * Zen Browser - Web Content Font & Clean Light/Dark Page Support
 */

/* Clean minimal dark glass look only on empty/new-tab pages */
@-moz-document url("about:blank"), url("about:newtab"), url("about:home") {
    :root, body, html {
        background-color: #141619 !important;
    }
}

/* Smooth font rendering without overriding website colors */
@-moz-document url-prefix(http), url-prefix(https), url-prefix(about:) {
    body, p, span, a, li, h1, h2, h3, h4, h5, h6, input, textarea, button {
        -webkit-font-smoothing: antialiased !important;
        -moz-osx-font-smoothing: grayscale !important;
        text-rendering: optimizeLegibility !important;
    }
}
ZENCONTENT

        # 3. Write user.js
        cat << 'ZENUSERJS' > "$profile/user.js"
// Enable userChrome.css customizations
user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);

// Keep website canvases normal (white on light pages, dark on dark pages);
// window transparency is handled cleanly by Hyprland compositor opacity + blur.
user_pref("browser.tabs.allow_transparent_browser", false);
user_pref("widget.transparent-windows", true);
user_pref("zen.widget.linux.transparency", true);

// Enable Compact Mode (hide BOTH top toolbar AND left sidebar together smoothly)
user_pref("zen.view.compact.enable-at-startup", true);
user_pref("zen.view.compact.toolbar-flash-popup", false);
user_pref("zen.view.compact.hide-toolbar", true);
user_pref("zen.view.compact.hide-tabbar", true);
user_pref("zen.view.compact.animate-sidebar", true);

// Disable heavy software/WebRender 42px acrylic blur on sidebar (Hyprland already blurs natively on GPU)
user_pref("zen.theme.acrylic-sidebar", false);
user_pref("mod.devdinc.hide-navbar.animation.enabled", false);

// Disable the hover-to-reveal sidebar and toolbar in compact mode
user_pref("zen.view.compact.show-sidebar-and-toolbar-on-hover", false);

// Remove the default 8px frame/borders around the browser content
user_pref("zen.theme.content-element-separation", 0);

// Two-bar layout (top toolbar + left sidebar) so Ctrl+S Compact Mode hides/shows BOTH together
user_pref("zen.view.sidebar-expanded", false);
user_pref("zen.view.use-single-toolbar", false);
user_pref("zen.tabs.show-newtab-vertical", false);
user_pref("zen.view.show-newtab-button-top", false);

// Floating URL bar behavior
user_pref("zen.urlbar.behavior", "float");

// New tab = blank page
user_pref("browser.newtabpage.enabled", false);
user_pref("browser.startup.homepage", "about:blank");
user_pref("browser.startup.page", 1);
user_pref("zen.urlbar.replace-newtab", false);

// Disable session restore
user_pref("browser.sessionstore.resume_session_once", false);
user_pref("browser.sessionstore.resume_from_crash", false);

// Window sync & memory management (prefer independent unsynced windows + auto-unload idle tabs)
user_pref("zen.window-sync.enabled", false);
user_pref("zen.window-sync.prefer-unsynced-windows", true);
user_pref("browser.tabs.unloadOnLowMemory", true);
user_pref("browser.tabs.unloadOnLowMemory.min_inactive_time", 300000);
user_pref("zen.glance.activation-modifiers", "alt");

// Calm dark-green text selection (instead of bright neon green)
user_pref("ui.highlight", "#426B3A");
user_pref("ui.highlighttext", "#D5FFCC");
user_pref("ui.textSelectBackground", "#426B3A");
user_pref("ui.textSelectForeground", "#D5FFCC");

// Font optimizations
user_pref("font.size.variable.x-western", 18);
user_pref("font.size.fixed.x-western", 15);
user_pref("font.minimum-size.x-western", 13);
ZENUSERJS

        # 4. Keep Zen's native Ctrl+S (zen-compact-mode-toggle) intact without conflicting overrides
        cat << 'ZENKEYS' > "$profile/customKeys.json"
{"key_openAddons":{"modifiers":"accel,shift","key":"A"},"zen-workspace-switch-10":{},"zen-workspace-switch-9":{},"zen-workspace-switch-8":{},"zen-workspace-switch-7":{},"zen-workspace-switch-6":{},"zen-workspace-switch-5":{},"zen-workspace-switch-4":{},"zen-workspace-switch-3":{},"zen-workspace-switch-2":{},"zen-workspace-switch-1":{}}
ZENKEYS

        # 5. Sync critical prefs directly into prefs.js too so existing profiles update cleanly
        PREFS_FILE="$profile/prefs.js"
        if [ -f "$PREFS_FILE" ]; then
            set_pref_in_file "$PREFS_FILE" "toolkit.legacyUserProfileCustomizations.stylesheets" "true"
            set_pref_in_file "$PREFS_FILE" "browser.tabs.allow_transparent_browser" "false"
            set_pref_in_file "$PREFS_FILE" "widget.transparent-windows" "true"
            set_pref_in_file "$PREFS_FILE" "zen.widget.linux.transparency" "true"
            set_pref_in_file "$PREFS_FILE" "zen.view.compact.enable-at-startup" "true"
            set_pref_in_file "$PREFS_FILE" "zen.view.compact.toolbar-flash-popup" "false"
            set_pref_in_file "$PREFS_FILE" "zen.view.compact.hide-toolbar" "true"
            set_pref_in_file "$PREFS_FILE" "zen.view.compact.hide-tabbar" "true"
            set_pref_in_file "$PREFS_FILE" "zen.view.compact.animate-sidebar" "true"
            set_pref_in_file "$PREFS_FILE" "zen.theme.acrylic-sidebar" "false"
            set_pref_in_file "$PREFS_FILE" "mod.devdinc.hide-navbar.animation.enabled" "false"
            set_pref_in_file "$PREFS_FILE" "zen.view.compact.show-sidebar-and-toolbar-on-hover" "false"
            set_pref_in_file "$PREFS_FILE" "zen.theme.content-element-separation" "0"
            set_pref_in_file "$PREFS_FILE" "zen.view.sidebar-expanded" "false"
            set_pref_in_file "$PREFS_FILE" "zen.view.use-single-toolbar" "false"
            set_pref_in_file "$PREFS_FILE" "zen.urlbar.behavior" '"float"'
            set_pref_in_file "$PREFS_FILE" "zen.window-sync.enabled" "false"
            set_pref_in_file "$PREFS_FILE" "zen.window-sync.prefer-unsynced-windows" "true"
            set_pref_in_file "$PREFS_FILE" "ui.highlight" '"#426B3A"'
            set_pref_in_file "$PREFS_FILE" "ui.highlighttext" '"#D5FFCC"'
            set_pref_in_file "$PREFS_FILE" "ui.textSelectBackground" '"#426B3A"'
            set_pref_in_file "$PREFS_FILE" "ui.textSelectForeground" '"#D5FFCC"'
        fi
    done
    echo -e "${GREEN}[OK] Glassy & Borderless Zen Browser theme applied successfully to all profiles!${NC}"
else
    echo -e "${YELLOW}[INFO] No Zen Browser profile found in ~/.config/zen or ~/.zen. Skipping configuration.${NC}"
fi

# Copy script to user bin
mkdir -p "$HOME/.local/share/bin"
if [ "$(realpath "$0" 2>/dev/null || echo "$0")" != "$(realpath "$HOME/.local/share/bin/setup-zen-browser-theme.sh" 2>/dev/null || echo "")" ]; then
    cp -f "$0" "$HOME/.local/share/bin/setup-zen-browser-theme.sh" 2>/dev/null || true
fi
chmod +x "$HOME/.local/share/bin/setup-zen-browser-theme.sh" 2>/dev/null || true

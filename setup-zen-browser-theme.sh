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
        mkdir -p "$profile/chrome/zen-themes/e34745fd-2b7f-4c16-b03a-6e29e5c3f20a"

        # 1. userChrome.css (Transparent & Borderless Minimal UI Chrome)
        cat << 'ZENCHROME' > "$profile/chrome/userChrome.css"
/*
 * Zen Browser - Glassy Minimal UI Chrome & Clean Light/Dark Web Content
 */

:root,
#main-window,
#navigator-toolbox,
#nav-bar,
#titlebar,
#TabsToolbar,
#zen-appcontent-navbar-container,
#zen-sidebar-top-buttons,
#appcontent,
#tabbrowser-tabpanels,
.browserSidebarContainer,
#content-deck,
#tabbrowser-deck {
    background-color: transparent !important;
    background: transparent !important;
    border: none !important;
    border-top: none !important;
    border-bottom: none !important;
    border-left: none !important;
    border-right: none !important;
    box-shadow: none !important;
    outline: none !important;
}

/* Remove default splitters, borders and status boxes */
#zen-sidebar-splitter,
#appcontent-splitter {
    display: none !important;
    width: 0 !important;
    max-width: 0 !important;
    min-width: 0 !important;
    visibility: collapse !important;
}

#statuspanel,
#browser-bottombox {
    display: none !important;
    visibility: collapse !important;
}

/* Rounded frame for web content area */
#appcontent {
    border-radius: 6px !important;
}
ZENCHROME

        # 2. userContent.css (Preserves normal light & dark pages, dark glass on blank/newtab)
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

        # 3. zen-themes.css + Hide Navbar mod CSS
        cat << 'ZENTHEMESCSS' > "$profile/chrome/zen-themes.css"
/* Zen Themes - Minimal Hidden Navbar */
@media (-moz-bool-pref: "zen.view.compact.hide-toolbar") {
  :root[zen-compact-mode="true"] #navigator-toolbox {
    border: none !important;
    box-shadow: none !important;
  }
}
ZENTHEMESCSS
        cp -f "$profile/chrome/zen-themes.css" "$profile/chrome/zen-themes/e34745fd-2b7f-4c16-b03a-6e29e5c3f20a/chrome.css"

        # 4. user.js
        cat << 'ZENUSERJS' > "$profile/user.js"
// Enable userChrome.css customizations
user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);

// Keep website canvases normal (white on light pages, dark on dark pages);
// window transparency is handled cleanly by Hyprland compositor opacity + blur.
user_pref("browser.tabs.allow_transparent_browser", false);
user_pref("widget.transparent-windows", true);
user_pref("zen.widget.linux.transparency", true);

// Enable Compact Minimal Mode
user_pref("zen.view.compact.enable-at-startup", true);
user_pref("zen.view.compact.toolbar-flash-popup", false);
user_pref("zen.view.compact.hide-toolbar", true);
user_pref("zen.view.compact.show-sidebar-and-toolbar-on-hover", false);

// Remove the default 8px frame/borders around the browser content
user_pref("zen.theme.content-element-separation", 0);

// Collapse sidebar and hide tabs
user_pref("zen.view.sidebar-expanded", false);
user_pref("zen.view.use-single-toolbar", true);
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

// Font optimizations
user_pref("font.size.variable.x-western", 18);
user_pref("font.size.fixed.x-western", 15);
user_pref("font.minimum-size.x-western", 13);
ZENUSERJS

        # 5. Sync critical prefs directly into prefs.js too so existing profiles update immediately
        PREFS_FILE="$profile/prefs.js"
        if [ -f "$PREFS_FILE" ]; then
            set_pref_in_file "$PREFS_FILE" "toolkit.legacyUserProfileCustomizations.stylesheets" "true"
            set_pref_in_file "$PREFS_FILE" "browser.tabs.allow_transparent_browser" "false"
            set_pref_in_file "$PREFS_FILE" "widget.transparent-windows" "true"
            set_pref_in_file "$PREFS_FILE" "zen.widget.linux.transparency" "true"
            set_pref_in_file "$PREFS_FILE" "zen.view.compact.enable-at-startup" "true"
            set_pref_in_file "$PREFS_FILE" "zen.view.compact.toolbar-flash-popup" "false"
            set_pref_in_file "$PREFS_FILE" "zen.view.compact.hide-toolbar" "true"
            set_pref_in_file "$PREFS_FILE" "zen.view.compact.show-sidebar-and-toolbar-on-hover" "false"
            set_pref_in_file "$PREFS_FILE" "zen.theme.content-element-separation" "0"
            set_pref_in_file "$PREFS_FILE" "zen.view.sidebar-expanded" "false"
            set_pref_in_file "$PREFS_FILE" "zen.view.use-single-toolbar" "true"
            set_pref_in_file "$PREFS_FILE" "zen.urlbar.behavior" '"float"'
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

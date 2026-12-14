#!/bin/sh
# probes.sh add|del: uprobes (entry + return) on GTK launch milestones (root)
G=/usr/lib/libgtk-4.so.1; A=/usr/lib/libadwaita-1.so.0; I=/usr/lib/libgio-2.0.so.0; V=/usr/lib/libvulkan.so.1; F=/usr/lib/libfontconfig.so.1; C=/usr/lib/libc.so.6; P=/usr/lib/libpangocairo-1.0.so.0
if [ "$1" = del ]; then perf probe -q -d 'probe_*:*'; exit 0; fi
add() { lib=$1; shift; for f in "$@"; do perf probe -q -x $lib --add "$f" && perf probe -q -x $lib --add "${f}_ret=$f%return" || echo "fail $f"; done; }
add $C __libc_start_main
add $I g_application_register g_application_activate
add $A adw_init
add $G gtk_init gdk_display_open gtk_settings_get_for_display gtk_icon_theme_get_for_display gtk_css_provider_load_from_resource gtk_css_provider_load_named gtk_builder_extend_with_template gtk_window_present gsk_renderer_realize_for_display gtk_widget_map
add $V vkCreateInstance vkCreateDevice
add $F FcInitLoadConfigAndFonts FcFontSort FcFontMatch
add $P pango_cairo_font_map_get_default

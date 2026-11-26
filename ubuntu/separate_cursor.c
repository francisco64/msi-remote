#define _GNU_SOURCE
#include <gio/gio.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* GNOME's extended physical desktop otherwise embeds a delayed cursor in video. */
static GVariant *separate_cursor(GVariant *parameters) {
    if (!parameters || !g_variant_is_of_type(parameters, G_VARIANT_TYPE("(a{sv})"))) return NULL;
    GVariant *properties = g_variant_get_child_value(parameters, 0);
    guint32 mode = 0;
    if (!g_variant_lookup(properties, "cursor-mode", "u", &mode) || mode != 1) {
        g_variant_unref(properties);
        return NULL;
    }
    GVariantDict dictionary;
    g_variant_dict_init(&dictionary, properties);
    g_variant_dict_insert(&dictionary, "cursor-mode", "u", 2u);
    GVariant *result = g_variant_ref_sink(g_variant_new("(@a{sv})", g_variant_dict_end(&dictionary)));
    g_variant_unref(properties);
    return result;
}

/* Keep native overview/window animations; only change the remote session request. */
static GVariant *allow_animations(GVariant *parameters) {
    if (!parameters || !g_variant_is_of_type(parameters, G_VARIANT_TYPE("(a{sv})"))) return NULL;
    GVariant *properties = g_variant_get_child_value(parameters, 0);
    gboolean disabled = FALSE;
    if (!g_variant_lookup(properties, "disable-animations", "b", &disabled) || !disabled) {
        g_variant_unref(properties);
        return NULL;
    }
    GVariantDict dictionary;
    g_variant_dict_init(&dictionary, properties);
    g_variant_dict_insert(&dictionary, "disable-animations", "b", FALSE);
    GVariant *result = g_variant_ref_sink(g_variant_new("(@a{sv})", g_variant_dict_end(&dictionary)));
    g_variant_unref(properties);
    return result;
}

#ifndef TEST
static void (*original_call)(GDBusProxy *, const gchar *, GVariant *, GDBusCallFlags, gint, GCancellable *, GAsyncReadyCallback, gpointer);
static pthread_once_t once = PTHREAD_ONCE_INIT;
static void resolve_call(void) {
    original_call = dlsym(RTLD_NEXT, "g_dbus_proxy_call");
    if (!original_call) abort();
}
void g_dbus_proxy_call(GDBusProxy *proxy, const gchar *method, GVariant *parameters,
                      GDBusCallFlags flags, gint timeout, GCancellable *cancellable,
                      GAsyncReadyCallback callback, gpointer user_data) {
    pthread_once(&once, resolve_call);
    const char *interface = g_dbus_proxy_get_interface_name(proxy);
    GVariant *replacement = NULL;
    if (interface && strcmp(interface, "org.gnome.Mutter.ScreenCast.Session") == 0 &&
        strcmp(method, "RecordVirtual") == 0)
        replacement = separate_cursor(parameters);
    if (interface && strcmp(interface, "org.gnome.Mutter.ScreenCast") == 0 &&
        strcmp(method, "CreateSession") == 0)
        replacement = allow_animations(parameters);
    if (!replacement) {
        original_call(proxy, method, parameters, flags, timeout, cancellable, callback, user_data);
        return;
    }
    g_variant_ref_sink(parameters);
    fprintf(stderr, "[MSI Remote] %s\n", strcmp(method, "CreateSession") == 0 ?
        "Keeping native animations enabled for this remote session" :
        "Using separate cursor metadata for the virtual display");
    original_call(proxy, method, replacement, flags, timeout, cancellable, callback, user_data);
    g_variant_unref(replacement);
    g_variant_unref(parameters);
}
#else
int main(void) {
    GError *error = NULL;
    GVariant *input = g_variant_parse(G_VARIANT_TYPE("(a{sv})"),
        "({'cursor-mode': <uint32 1>, 'is-platform': <true>},)", NULL, NULL, &error);
    g_assert_no_error(error);
    GVariant *output = separate_cursor(input);
    g_assert_nonnull(output);
    GVariant *properties = g_variant_get_child_value(output, 0);
    guint32 mode = 0; gboolean platform = FALSE;
    g_assert_true(g_variant_lookup(properties, "cursor-mode", "u", &mode));
    g_assert_cmpuint(mode, ==, 2);
    g_assert_true(g_variant_lookup(properties, "is-platform", "b", &platform));
    g_assert_true(platform);
    g_assert_null(separate_cursor(output));
    g_variant_unref(properties);
    properties = g_variant_get_child_value(input, 0);
    g_assert_true(g_variant_lookup(properties, "cursor-mode", "u", &mode));
    g_assert_cmpuint(mode, ==, 1);
    g_variant_unref(properties); g_variant_unref(input); g_variant_unref(output);
    input = g_variant_parse(G_VARIANT_TYPE("(a{sv})"),
        "({'disable-animations': <true>, 'remote-desktop-session-id': <'test'>},)", NULL, NULL, &error);
    g_assert_no_error(error);
    output = allow_animations(input);
    g_assert_nonnull(output);
    properties = g_variant_get_child_value(output, 0);
    gboolean disabled = TRUE; const gchar *session = NULL;
    g_assert_true(g_variant_lookup(properties, "disable-animations", "b", &disabled));
    g_assert_false(disabled);
    g_assert_true(g_variant_lookup(properties, "remote-desktop-session-id", "&s", &session));
    g_assert_cmpstr(session, ==, "test");
    g_assert_null(allow_animations(output));
    g_variant_unref(properties);
    properties = g_variant_get_child_value(input, 0);
    g_assert_true(g_variant_lookup(properties, "disable-animations", "b", &disabled));
    g_assert_true(disabled);
    g_variant_unref(properties); g_variant_unref(input); g_variant_unref(output);
    puts("Passed: cursor and animation rewrites preserve all other properties and the original request");
}
#endif

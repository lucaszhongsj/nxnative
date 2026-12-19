// Runtime picture shape (picture_follow): the front end requests a shape and the host writes it into the frame step state page
// (loader.c dm_fps_state_apply / dm_picture_shape_request), applying a change at the game's first read of each frame.
#include "../loader.c"
#include <stdio.h>
#include <string.h>

int dm_guest_file_map_bss(const char *name, void *base, size_t len) { (void)name; (void)base; (void)len; return 0; }
static uint32_t g_pic_w, g_pic_h;
void mtl_present_picture(uint32_t w, uint32_t h) { g_pic_w = w; g_pic_h = h; }
struct dm_flags g_flag;
uint64_t now_ns(void) { return 0; }
void gate_register(uint64_t a, const char *k, int n, uint64_t o) { (void)a; (void)k; (void)n; (void)o; }
void hlecount_seal(void) {}
void *hlecount_wrap(const char *kind, const char *name, void *fn) { (void)kind; (void)name; return fn; }
static uint64_t missing;
uint64_t resolve_import(module_t *m, const char *name) { (void)m; (void)name; return (uint64_t)&missing; }
int hle_implements(const char *name) { (void)name; return 0; }
int svc_nro_deactivate(module_t *m) { m->loaded = 0; return 1; }
void dm_thread_service_connect(void) {}
void dm_exl_sync_all(void) {}

static uint8_t g_page[0x280];
static int g_cases, g_fails;
static uint32_t at(size_t off) { uint32_t v; memcpy(&v, g_page + off, 4); return v; }
static float atf(size_t off) { float v; memcpy(&v, g_page + off, 4); return v; }
static void check(int ok, const char *why) { g_cases++; if (ok) printf("✓ %s\n", why); else { printf("✗ %s\n", why); g_fails++; } }
static void shape(float a, uint32_t want_w, uint32_t want_h, const char *why) {
    g_cases++; memset(g_page, 0, sizeof g_page);
    dm_picture_shape_request(a, 0, 0);
    dm_fps_state_apply();
    uint32_t w = at(0x64), h = at(0x48);
    if (w != want_w || h != want_h) { printf("✗ %s: request %.3f gave %ux%u, wanted %ux%u\n", why, a, w, h, want_w, want_h); g_fails++; }
    else printf("✓ %s: request %.3f → %ux%u\n", why, a, w, h);
}
int main(void) {
    dm_fps_state = g_page; g_fps_mod = "test";
    shape(0.92f, 1880, 2040, "a 19.5:9 phone standing up: its upper half's shape");
    check(at(0x54) == 0xffffffffu, "every conversion site of the adapter's stubs follows the shape (state +0x54)");
    check(atf(0x80) == 0.0f, "a narrower picture clears the HUD's edge shift");
    shape(1.12f, 0, 0, "a 16:9 phone standing up is outside the range: 16:9");
    shape(2.17f, 1920, 888, "a 19.5:9 phone lying down");
    shape(0.90f, 0, 0, "below the portrait band: 16:9");
    shape(2.19f, 0, 0, "above the landscape band: 16:9");
    // A turn: the change lands in the request record, applied at the frame's first read (the game's frame_commit below)
    memset(g_page, 0, sizeof g_page); g_pic_w = g_pic_h = 0;
    dm_picture_shape_request(2.17f, 0, 0);
    dm_fps_state_apply();
    check(at(0x64) == 1920 && at(0x48) == 888 && g_pic_w == 1920 && g_pic_h == 888, "the boot picture keeps the requested shape, and the present is told its rectangle");
    check(at(0x68) == 1920 && at(0x6c) == 2040, "the window holds every accepted shape (1920x2040)");
    dm_picture_shape_request(0.92f, 0, 0);
    check(at(0x64) == 1920 && at(0x48) == 888 && at(0x204) == 1880 && at(0x208) == 2040, "the record names the picture (1880x2040) and waits for the frame's read");
    { uint32_t seq = at(0x200), req[6]; memcpy(req, g_page + 0x204, sizeof req);
      memcpy(g_page + 0x64, req + 0, 4); memcpy(g_page + 0x48, req + 1, 4);
      memcpy(g_page + 0x58, req + 4, 4); memcpy(g_page + 0x21c, &seq, 4); }
    check(at(0x64) == 1880 && at(0x48) == 2040, "the frame applies it: the picture follows inside the same window");
    check(at(0x68) == 1920 && at(0x6c) == 2040, "the window keeps its size while the game runs");
    // The picture's output is capped to the view's pixels
    dm_picture_shape_request(0.92f, 1206, 2622);
    check(at(0x204) == 1200 && at(0x208) == 1304, "a standing phone's picture is capped to the view's width (1200x1304)");
    shape(0.0f, 0, 0, "no request: 16:9");
    printf("== %d checks, %d failed ==\n", g_cases, g_fails);
    return g_fails != 0;
}

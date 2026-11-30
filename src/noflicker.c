/* BYOND вешает WS_EX_TRANSPARENT на контейнеры браузеров поверх карты, Wine такие
 * окна не вырезает из области D3D, и карта их затирает -> мерцание. Снимаем флаг.
 *
 * Заодно следим за режимом экрана: иногда он сам уезжает в 800x600 (похоже, DXVK)
 * и игра рисуется в углу. Возвращаем родной и пишем в modechange.log, чтобы
 * когда-нибудь поймать, кто его меняет. */
#include <windows.h>
#include <tlhelp32.h>
#include <stdio.h>
#include <string.h>

#define LOG_PATH "C:\\byond-fix\\modechange.log"

static FILE *logf;

static BOOL CALLBACK fix_child(HWND h, LPARAM l)
{
    char cls[32];
    LONG ex = GetWindowLongA(h, GWL_EXSTYLE);
    if (!(ex & WS_EX_TRANSPARENT)) return TRUE;
    if (!GetClassNameA(h, cls, sizeof(cls)) || strcmp(cls, "#32770")) return TRUE;
    if (!FindWindowExA(h, NULL, "Chrome_WidgetWin_0", NULL)) return TRUE;
    SetWindowLongA(h, GWL_EXSTYLE, ex & ~WS_EX_TRANSPARENT);
    return TRUE;
}

static BOOL CALLBACK fix_top(HWND h, LPARAM l)
{
    EnumChildWindows(h, fix_child, 0);
    return TRUE;
}

static BOOL byond_running(void)
{
    PROCESSENTRY32 pe = { sizeof(pe) };
    BOOL found = FALSE;
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snap == INVALID_HANDLE_VALUE) return TRUE;
    if (Process32First(snap, &pe)) do {
        if (!_stricmp(pe.szExeFile, "byond.exe") || !_stricmp(pe.szExeFile, "dreamseeker.exe")) { found = TRUE; break; }
    } while (Process32Next(snap, &pe));
    CloseHandle(snap);
    return found;
}

static void logmsg(const char *fmt, ...)
{
    SYSTEMTIME t;
    va_list ap;
    if (!logf && !(logf = fopen(LOG_PATH, "a"))) return;
    GetLocalTime(&t);
    fprintf(logf, "%04d-%02d-%02d %02d:%02d:%02d.%03d ", t.wYear, t.wMonth, t.wDay,
            t.wHour, t.wMinute, t.wSecond, t.wMilliseconds);
    va_start(ap, fmt);
    vfprintf(logf, fmt, ap);
    va_end(ap);
    fputc('\n', logf);
    fflush(logf);
}

static BOOL CALLBACK log_top(HWND h, LPARAM l)
{
    char title[128], cls[64];
    RECT r;
    DWORD pid;
    if (!IsWindowVisible(h)) return TRUE;
    GetWindowTextA(h, title, sizeof(title));
    GetClassNameA(h, cls, sizeof(cls));
    GetWindowRect(h, &r);
    GetWindowThreadProcessId(h, &pid);
    logmsg("  окно pid=%lu %s '%s' %ld,%ld %ldx%ld style=%08lx ex=%08lx%s%s", pid, cls, title,
           r.left, r.top, r.right - r.left, r.bottom - r.top,
           GetWindowLongA(h, GWL_STYLE), GetWindowLongA(h, GWL_EXSTYLE),
           h == GetForegroundWindow() ? " [фокус]" : "", IsZoomed(h) ? " [развёрнуто]" : "");
    return TRUE;
}

static DWORD want_w, want_h;
static int resets;  /* за последнюю минуту */
static DWORD resets_since;

static void watch_mode(void)
{
    DEVMODEA d = { 0 };
    d.dmSize = sizeof(d);
    if (!EnumDisplaySettingsA(NULL, ENUM_CURRENT_SETTINGS, &d)) return;
    if (d.dmPelsWidth == want_w && d.dmPelsHeight == want_h) return;

    if (GetTickCount() - resets_since > 60000) { resets = 0; resets_since = GetTickCount(); }
    if (resets == 5) {
        logmsg("режим сбрасывали 5 раз за минуту и его снова меняют, больше не трогаю до следующей минуты");
        resets++;
    }
    if (resets > 5) return;

    logmsg("режим экрана сменился на %lux%lu@%lu (ожидался %lux%lu)", d.dmPelsWidth, d.dmPelsHeight,
           d.dmDisplayFrequency, want_w, want_h);
    EnumWindows(log_top, 0);
    logmsg("  сброс: ChangeDisplaySettings(NULL)=%ld", ChangeDisplaySettingsA(NULL, 0));
    EnumDisplaySettingsA(NULL, ENUM_CURRENT_SETTINGS, &d);
    if (d.dmPelsWidth != want_w || d.dmPelsHeight != want_h) {
        DEVMODEA n = { 0 };
        n.dmSize = sizeof(n);
        n.dmPelsWidth = want_w;
        n.dmPelsHeight = want_h;
        n.dmFields = DM_PELSWIDTH | DM_PELSHEIGHT;
        logmsg("  сброс явно на %lux%lu=%ld", want_w, want_h, ChangeDisplaySettingsA(&n, 0));
    }
    resets++;
}

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d)
{
    int idle = 0;
    DEVMODEA m = { 0 };
    CreateMutexA(NULL, TRUE, "byond-noflicker");
    if (GetLastError() == ERROR_ALREADY_EXISTS) return 0;

    /* текущий мог уже уехать, поэтому берём самый большой из списка */
    m.dmSize = sizeof(m);
    for (DWORD i = 0; EnumDisplaySettingsA(NULL, i, &m); i++)
        if (m.dmPelsWidth * m.dmPelsHeight > want_w * want_h) { want_w = m.dmPelsWidth; want_h = m.dmPelsHeight; }
    resets_since = GetTickCount();

    while (idle < 60) {
        EnumWindows(fix_top, 0);
        if (want_w) watch_mode();
        idle = byond_running() ? 0 : idle + 1;
        Sleep(500);
    }
    return 0;
}

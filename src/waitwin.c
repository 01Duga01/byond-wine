/* waitwin.exe [--visible] SECS
 * Ждёт главное окно byond.exe (#32770, заголовок "... BYOND"). Код 0 если дождались. */
#include <windows.h>
#include <tlhelp32.h>
#include <string.h>

static DWORD byond_pids[64];
static int nbyond;
static int want_visible, found;

static void scan_pids(void)
{
    PROCESSENTRY32 pe = { sizeof(pe) };
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    nbyond = 0;
    if (snap == INVALID_HANDLE_VALUE) return;
    if (Process32First(snap, &pe)) do {
        if (!_stricmp(pe.szExeFile, "byond.exe") && nbyond < 64) byond_pids[nbyond++] = pe.th32ProcessID;
    } while (Process32Next(snap, &pe));
    CloseHandle(snap);
}

static BOOL CALLBACK check(HWND h, LPARAM l)
{
    char cls[16], t[256];
    DWORD pid;
    size_t n;
    int i;
    GetWindowThreadProcessId(h, &pid);
    for (i = 0; i < nbyond && byond_pids[i] != pid; i++);
    if (i == nbyond) return TRUE;
    if (!GetClassNameA(h, cls, sizeof(cls)) || strcmp(cls, "#32770")) return TRUE;
    n = GetWindowTextA(h, t, sizeof(t));
    if (n < 5 || strcmp(t + n - 5, "BYOND")) return TRUE;
    if (want_visible && !IsWindowVisible(h)) return TRUE;
    found = 1;
    return FALSE;
}

int main(int argc, char **argv)
{
    int secs = 30, a = 1;
    DWORD end;
    if (a < argc && !strcmp(argv[a], "--visible")) { want_visible = 1; a++; }
    if (a < argc) secs = atoi(argv[a]);
    end = GetTickCount() + secs * 1000;
    do {
        scan_pids();
        found = 0;
        EnumWindows(check, 0);
        if (found) return 0;
        Sleep(50);
    } while ((int)(end - GetTickCount()) > 0);
    return 1;
}

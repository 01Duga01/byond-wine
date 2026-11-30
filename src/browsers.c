/* Для reconnect-guard: окна dreamseeker.exe и url браузера в каждом.
 *   T <winpid> <X-окно hex> <заголовок utf-8, может быть пустым>
 *   B <winpid> <x> <y> <w> <h> <visible> <url> */
#include <windows.h>
#include <tlhelp32.h>
#include <stdio.h>
#include <string.h>

static char url[512];

static BOOL CALLBACK find_browser(HWND h, LPARAM l)
{
    char cls[64];
    if (GetClassNameA(h, cls, sizeof(cls)) && !strcmp(cls, "Chrome_WidgetWin_1")) {
        GetWindowTextA(h, url, sizeof(url));
        return FALSE;
    }
    return TRUE;
}

static DWORD cur_pid;

static BOOL CALLBACK top(HWND h, LPARAM l)
{
    DWORD pid;
    RECT r;
    GetWindowThreadProcessId(h, &pid);
    if (pid != cur_pid) return TRUE;
    if (!GetWindow(h, GW_OWNER) && IsWindowVisible(h)) {
        WCHAR wt[256];
        char t[768] = "";
        /* по X-окну reconnect-guard узнаёт unix PID (_NET_WM_PID) */
        ULONG_PTR xid = (ULONG_PTR)GetPropA(h, "__wine_x11_whole_window");
        if (GetWindowTextW(h, wt, 256))
            WideCharToMultiByte(CP_UTF8, 0, wt, -1, t, sizeof(t), NULL, NULL);
        printf("T %lu %lx %s\n", (unsigned long)pid, (unsigned long)xid, t);
    }
    url[0] = 0;
    EnumChildWindows(h, find_browser, 0);
    if (!url[0]) return TRUE;
    GetWindowRect(h, &r);
    printf("B %lu %ld %ld %ld %ld %d %s\n", (unsigned long)pid, r.left, r.top,
           r.right - r.left, r.bottom - r.top, IsWindowVisible(h) ? 1 : 0, url);
    return TRUE;
}

int main(void)
{
    PROCESSENTRY32 pe = { sizeof(pe) };
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snap == INVALID_HANDLE_VALUE) return 1;
    if (Process32First(snap, &pe)) do {
        if (_stricmp(pe.szExeFile, "dreamseeker.exe")) continue;
        cur_pid = pe.th32ProcessID;
        EnumWindows(top, 0);
    } while (Process32Next(snap, &pe));
    CloseHandle(snap);
    return 0;
}

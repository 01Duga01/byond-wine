/* Ручной сброс режима экрана, если игра опять в углу 800x600, а noflicker не запущен. */
#include <windows.h>
#include <stdio.h>

int main(void)
{
    DEVMODEA m = { 0 }, best = { 0 };
    m.dmSize = best.dmSize = sizeof(m);
    printf("было: %dx%d\n", GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN));
    printf("ChangeDisplaySettings(NULL)=%ld\n", ChangeDisplaySettingsA(NULL, 0));

    /* не помогло -> явно самый большой */
    for (DWORD i = 0; EnumDisplaySettingsA(NULL, i, &m); i++)
        if (m.dmPelsWidth * m.dmPelsHeight > best.dmPelsWidth * best.dmPelsHeight) best = m;
    if (best.dmPelsWidth && (DWORD)GetSystemMetrics(SM_CXSCREEN) != best.dmPelsWidth) {
        best.dmFields = DM_PELSWIDTH | DM_PELSHEIGHT;
        printf("явно %lux%lu: %ld\n", best.dmPelsWidth, best.dmPelsHeight, ChangeDisplaySettingsA(&best, 0));
    }
    printf("стало: %dx%d\n", GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN));
    return 0;
}

/* plugmin.exe: 넥슨 플러그 창을 최소화해요. azurctl.sh가 게임이 켜지면 Wine 안에서 불러요.
 *
 * 넥슨 플러그는 Wine에서 소프트웨어 렌더링(SwiftShader)으로 화면을 그려요. 게임이 전체 화면이어도 Wine은
 * 넥슨 플러그 창이 가려졌다고 알려 주지 않아서, 게임 내내 CPU를 50~60% 써요. 최소화하면 그리기를 멈춰요.
 *
 *   plugmin.exe          넥슨 플러그의 보이는 창을 최소화해요 (최소화한 창이 없으면 종료 코드 1)
 *   plugmin.exe /restore 최소화된 넥슨 플러그 창을 다시 띄워요 (게임이 꺼진 뒤)
 *   plugmin.exe /list    대상 창만 보여 주고 아무것도 바꾸지 않아요
 *   plugmin.exe /focusgame  게임 창을 Wine의 앞 창(포그라운드)으로 만들어요. 이미 앞이면 아무것도 안 해요
 *                        (종료 코드 0: 바꿨음, 2: 이미 앞, 1: 게임 창 없음)
 *   plugmin.exe /fg      지금 앞 창이 어느 프로그램 것인지 보여 줘요
 *
 * /focusgame이 필요한 까닭: 게임이 켜져도 Wine은 바탕 화면(explorer.exe)을 앞 창으로 둬서, 게임 창을 한 번
 * 클릭하기 전까지 듀얼센스 입력과 라이트바가 게임에 가지 않아요. 클릭과 같은 일을 해 줘요.
 *
 * 빌드: x86_64-w64-mingw32-gcc -O2 -municode -mconsole -o plugmin.exe plugmin.c
 */
#include <windows.h>
#include <stdio.h>
#include <wchar.h>

static BOOL list_only, restore;
static int count;
static HWND game_window;

static BOOL exe_name(DWORD pid, wchar_t *out, DWORD len)
{
    HANDLE p = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    wchar_t path[MAX_PATH];
    DWORD n = MAX_PATH;
    BOOL ok = FALSE;

    if (!p) return FALSE;
    if (QueryFullProcessImageNameW(p, 0, path, &n))
    {
        const wchar_t *base = wcsrchr(path, L'\\');
        lstrcpynW(out, base ? base + 1 : path, len);
        ok = TRUE;
    }
    CloseHandle(p);
    return ok;
}

/* 게임의 본 창: 보이고, 다른 창에 딸리지 않았고, 제목이 있는 AzurPromilia.exe 창 */
static BOOL CALLBACK find_game(HWND hwnd, LPARAM unused)
{
    DWORD pid = 0;
    wchar_t name[MAX_PATH], title[256];

    if (!IsWindowVisible(hwnd) || GetWindow(hwnd, GW_OWNER)) return TRUE;
    if (GetWindowTextW(hwnd, title, 256) <= 0) return TRUE;
    GetWindowThreadProcessId(hwnd, &pid);
    if (!exe_name(pid, name, MAX_PATH) || _wcsicmp(name, L"AzurPromilia.exe")) return TRUE;
    game_window = hwnd;
    return FALSE;
}

static int focus_game(void)
{
    EnumWindows(find_game, 0);
    if (!game_window) return 1;
    if (GetForegroundWindow() == game_window) return 2;
    if (IsIconic(game_window)) return 1;   /* 사용자가 내려 둔 창은 건드리지 않아요 */
    SetForegroundWindow(game_window);
    return GetForegroundWindow() == game_window ? 0 : 3;
}

static int show_foreground(void)
{
    HWND fg = GetForegroundWindow();
    DWORD pid = 0;
    wchar_t name[MAX_PATH] = L"?";

    if (fg) { GetWindowThreadProcessId(fg, &pid); exe_name(pid, name, MAX_PATH); }
    wprintf(L"%p %ls\n", (void *)fg, name);
    return 0;
}

static BOOL is_plug(DWORD pid)
{
    HANDLE p = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    wchar_t path[MAX_PATH];
    DWORD n = MAX_PATH;
    BOOL ok = FALSE;

    if (!p) return FALSE;
    if (QueryFullProcessImageNameW(p, 0, path, &n))
    {
        const wchar_t *base = wcsrchr(path, L'\\');
        ok = _wcsicmp(base ? base + 1 : path, L"NexonPlug.exe") == 0;
    }
    CloseHandle(p);
    return ok;
}

static BOOL CALLBACK each_window(HWND hwnd, LPARAM unused)
{
    DWORD pid = 0;
    LONG_PTR exstyle = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
    wchar_t title[256], cls[256];

    /* 넥슨 플러그의 본 창만: 보이고, (최소화할 때는 아직 최소화 전이고 / 되살릴 때는 최소화된), 다른 창에 딸리지 않았고, 제목이 있는 창 */
    if (!IsWindowVisible(hwnd) || GetWindow(hwnd, GW_OWNER)) return TRUE;
    if (restore ? !IsIconic(hwnd) : IsIconic(hwnd)) return TRUE;
    if (exstyle & WS_EX_TOOLWINDOW) return TRUE;
    if (GetWindowTextW(hwnd, title, 256) <= 0) return TRUE;
    GetWindowThreadProcessId(hwnd, &pid);
    if (!is_plug(pid)) return TRUE;

    GetClassNameW(hwnd, cls, 256);
    if (list_only)
        wprintf(L"%p class=%ls style=%08lx\n", (void *)hwnd, cls, (unsigned long)GetWindowLongPtrW(hwnd, GWL_STYLE));
    else if (restore)
        ShowWindowAsync(hwnd, SW_RESTORE);
    else
        ShowWindowAsync(hwnd, SW_SHOWMINNOACTIVE);  /* 다른 창의 포커스를 빼앗지 않아요 */
    count++;
    return TRUE;
}

int wmain(int argc, wchar_t **argv)
{
    if (argc > 1 && _wcsicmp(argv[1], L"/focusgame") == 0) return focus_game();
    if (argc > 1 && _wcsicmp(argv[1], L"/fg") == 0) return show_foreground();
    list_only = argc > 1 && _wcsicmp(argv[1], L"/list") == 0;
    restore = argc > 1 && _wcsicmp(argv[1], L"/restore") == 0;
    EnumWindows(each_window, 0);
    return count ? 0 : 1;
}

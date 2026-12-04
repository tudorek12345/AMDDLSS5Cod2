#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <d3d9.h>
#include <d3d11.h>
#include <dxgi.h>
#include <MinHook.h>
#include <cstring>
#include <cwchar>

namespace {
using Create9 = IDirect3D9* (WINAPI*)(UINT);



constexpr DWORD kAmdLoadLibrary = 0x3605c;
constexpr DWORD kAmdGetProcAddress = 0x36054;
constexpr DWORD kAmdCreateDevice = 0x1200;
constexpr DWORD kAmdCreateDeviceAndSwapChain = 0x1360;
constexpr DWORD kAmdCreateFactory = 0x1730;
constexpr DWORD kAmdCreateFactory1 = 0x17e0;
struct Route {
    const wchar_t* moduleName;
    const char* exportName;
    DWORD hookOffset;
    HMODULE module = nullptr;
    FARPROC trampoline = nullptr;
};

Route routes[] = {
    {L"d3d11.dll", "D3D11CreateDevice", kAmdCreateDevice},
    {L"d3d11.dll", "D3D11CreateDeviceAndSwapChain", kAmdCreateDeviceAndSwapChain},
    {L"dxgi.dll", "CreateDXGIFactory", kAmdCreateFactory},
    {L"dxgi.dll", "CreateDXGIFactory1", kAmdCreateFactory1},
};

INIT_ONCE init = INIT_ONCE_STATIC_INIT;
HMODULE amdBridge;
HMODULE dgVoodoo;
Create9 create9;
wchar_t localDirectory[MAX_PATH];
wchar_t systemD3D9[MAX_PATH];

bool Sibling(const wchar_t* name, wchar_t (&path)[MAX_PATH]) {
    return wcscpy_s(path, localDirectory) == 0 && wcscat_s(path, name) == 0;
}

void Log(const char* value) {
    wchar_t path[MAX_PATH];
    if (!Sibling(L"bridge-route.log", path)) return;
    const HANDLE file = CreateFileW(path, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE,
                                    nullptr, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) return;
    DWORD written = 0;
    WriteFile(file, value, static_cast<DWORD>(std::strlen(value)), &written, nullptr);
    WriteFile(file, "\r\n", 2, &written, nullptr);
    CloseHandle(file);
}

FARPROC WINAPI ResolveForAmdBridge(HMODULE module, LPCSTR name) {
    if (reinterpret_cast<ULONG_PTR>(name) > 0xffff) {
        for (const Route& route : routes) {
            if (module == route.module && route.trampoline && std::strcmp(name, route.exportName) == 0) {
                return route.trampoline;
            }
        }
    }
    return GetProcAddress(module, name);
}

thread_local bool routingFrameApi = false;

template<typename Function, typename... Args>
HRESULT ForwardHook(Route& route, Args... args) {
    if (routingFrameApi) {
        return reinterpret_cast<Function>(route.trampoline)(args...);
    }
    routingFrameApi = true;
    Log(route.exportName);
    const auto hook = reinterpret_cast<Function>(reinterpret_cast<BYTE*>(amdBridge) + route.hookOffset);
    const HRESULT result = hook(args...);
    if (FAILED(result)) Log("AMDLSS5 graphics callback returned failure");
    routingFrameApi = false;
    return result;
}

HRESULT WINAPI InterceptD3D11CreateDevice(IDXGIAdapter* adapter, D3D_DRIVER_TYPE driver,
    HMODULE software, UINT flags, const D3D_FEATURE_LEVEL* levels, UINT count,
    UINT sdk, ID3D11Device** device, D3D_FEATURE_LEVEL* obtained, ID3D11DeviceContext** context) {
    return ForwardHook<decltype(&D3D11CreateDevice)>(routes[0], adapter, driver,
        software, flags, levels, count, sdk, device, obtained, context);
}

HRESULT WINAPI InterceptD3D11CreateDeviceAndSwapChain(IDXGIAdapter* adapter, D3D_DRIVER_TYPE driver,
    HMODULE software, UINT flags, const D3D_FEATURE_LEVEL* levels, UINT count,
    UINT sdk, const DXGI_SWAP_CHAIN_DESC* description, IDXGISwapChain** swapChain,
    ID3D11Device** device, D3D_FEATURE_LEVEL* obtained, ID3D11DeviceContext** context) {
    return ForwardHook<decltype(&D3D11CreateDeviceAndSwapChain)>(routes[1], adapter, driver,
        software, flags, levels, count, sdk, description, swapChain, device, obtained, context);
}

HRESULT WINAPI InterceptCreateDXGIFactory(REFIID iid, void** factory) {
    using CreateFactory = HRESULT (WINAPI*)(REFIID, void**);
    return ForwardHook<CreateFactory, REFIID, void**>(routes[2], iid, factory);
}

HRESULT WINAPI InterceptCreateDXGIFactory1(REFIID iid, void** factory) {
    using CreateFactory = HRESULT (WINAPI*)(REFIID, void**);
    return ForwardHook<CreateFactory, REFIID, void**>(routes[3], iid, factory);
}

bool EnterGraphicsApis() {
    const FARPROC adapters[] = {
        reinterpret_cast<FARPROC>(InterceptD3D11CreateDevice),
        reinterpret_cast<FARPROC>(InterceptD3D11CreateDeviceAndSwapChain),
        reinterpret_cast<FARPROC>(InterceptCreateDXGIFactory),
        reinterpret_cast<FARPROC>(InterceptCreateDXGIFactory1),
    };
    if (MH_Initialize() != MH_OK) return false;
    for (unsigned i = 0; i < _countof(routes); ++i) {
        Route& route = routes[i];
        route.module = LoadLibraryExW(route.moduleName, nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
        const auto target = route.module ? GetProcAddress(route.module, route.exportName) : nullptr;
        void* original = nullptr;
        if (!target || MH_CreateHook(reinterpret_cast<void*>(target),
                                    reinterpret_cast<void*>(adapters[i]), &original) != MH_OK) {
            Log(route.exportName);
            MH_Uninitialize();
            return false;
        }
        route.trampoline = reinterpret_cast<FARPROC>(original);
    }
    if (MH_EnableHook(MH_ALL_HOOKS) != MH_OK) {
        MH_Uninitialize();
        return false;
    }
    return true;
}

HMODULE WINAPI LoadForAmdBridge(LPCWSTR path) {
    if (path && _wcsicmp(path, systemD3D9) == 0) {
        Log("AMDLSS5 requested system Direct3D 9; forwarding to dgVoodoo");
        return dgVoodoo;
    }
    return LoadLibraryW(path);
}

bool ReplaceImport(HMODULE module, DWORD offset, FARPROC expected, FARPROC replacement) {
    auto slot = reinterpret_cast<void* volatile*>(reinterpret_cast<BYTE*>(module) + offset);
    MEMORY_BASIC_INFORMATION info{};
    if (!VirtualQuery(const_cast<void**>(slot), &info, sizeof(info)) ||
        info.AllocationBase != module || *slot != reinterpret_cast<void*>(expected)) return false;

    DWORD protection = 0;
    if (!VirtualProtect(const_cast<void**>(slot), sizeof(void*), PAGE_READWRITE, &protection)) return false;
    const void* previous = InterlockedCompareExchangePointer(
        slot, reinterpret_cast<void*>(replacement), reinterpret_cast<void*>(expected));
    DWORD unused = 0;
    VirtualProtect(const_cast<void**>(slot), sizeof(void*), protection, &unused);
    return previous == reinterpret_cast<void*>(expected);
}

BOOL CALLBACK Prepare(PINIT_ONCE, PVOID, PVOID*) {
    HMODULE self = nullptr;
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                            GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                            reinterpret_cast<LPCWSTR>(&Prepare), &self)) return TRUE;
    const DWORD used = GetModuleFileNameW(self, localDirectory, MAX_PATH);
    if (!used || used >= MAX_PATH) return TRUE;
    wchar_t* separator = wcsrchr(localDirectory, L'\\');
    if (!separator) return TRUE;
    *(separator + 1) = L'\0';

    wchar_t path[MAX_PATH];
    constexpr DWORD flags = LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32;
    if (!Sibling(L"cod2-dgvoodoo.dll", path)) return TRUE;
    dgVoodoo = LoadLibraryExW(path, nullptr, flags);
    if (!dgVoodoo) { Log("dgVoodoo load failed"); return TRUE; }
    create9 = reinterpret_cast<Create9>(GetProcAddress(dgVoodoo, "Direct3DCreate9"));
    if (!create9 || !Sibling(L"cod2-amdlss5.dll", path)) return TRUE;
    wchar_t disabled[3];
    if (GetEnvironmentVariableW(L"COD2_AMDLSS5", disabled, _countof(disabled)) == 1 &&
        disabled[0] == L'0') return TRUE;

    wchar_t profileDirectory[MAX_PATH];
    wchar_t profileFile[MAX_PATH];
    bool localProfile = Sibling(L"AMDLSS5-CoD2\\profile", profileDirectory) &&
        Sibling(L"AMDLSS5-CoD2\\profile\\amdlss5_calco.ini", profileFile) &&
        GetFileAttributesW(profileFile) != INVALID_FILE_ATTRIBUTES;
    if (!localProfile) {
        const DWORD profileLength = GetEnvironmentVariableW(L"LOCALAPPDATA", profileDirectory, MAX_PATH);
        localProfile = profileLength > 0 && profileLength < MAX_PATH &&
            wcscat_s(profileDirectory, L"\\AMDLSS5\\CallOfDuty2\\profile") == 0 &&
            wcscpy_s(profileFile, profileDirectory) == 0 &&
            wcscat_s(profileFile, L"\\amdlss5_calco.ini") == 0 &&
            GetFileAttributesW(profileFile) != INVALID_FILE_ATTRIBUTES;
    }
    if (localProfile && !SetEnvironmentVariableW(L"AMDLSS5_CALCO_PASTA", profileDirectory)) {
        Log("AMDLSS5 profile path could not be set; using dgVoodoo");
        return TRUE;
    }
    amdBridge = LoadLibraryExW(path, nullptr, flags);
    if (!amdBridge) { Log("AMDLSS5 load failed; using dgVoodoo"); return TRUE; }
    const auto amdCreate = reinterpret_cast<Create9>(GetProcAddress(amdBridge, "Direct3DCreate9"));
    const UINT usedSystem = GetSystemDirectoryW(systemD3D9, MAX_PATH);
    if (!amdCreate || !usedSystem || usedSystem >= MAX_PATH ||
        wcscat_s(systemD3D9, L"\\d3d9.dll") != 0) return TRUE;

    HMODULE kernel = GetModuleHandleW(L"kernel32.dll");
    const FARPROC getProc = GetProcAddress(kernel, "GetProcAddress");
    const FARPROC load = GetProcAddress(kernel, "LoadLibraryW");
    if (!ReplaceImport(amdBridge, kAmdGetProcAddress, getProc, reinterpret_cast<FARPROC>(ResolveForAmdBridge))) {
        Log("AMDLSS5 resolver import did not match; using dgVoodoo");
        return TRUE;
    }
    if (!ReplaceImport(amdBridge, kAmdLoadLibrary, load, reinterpret_cast<FARPROC>(LoadForAmdBridge))) {
        ReplaceImport(amdBridge, kAmdGetProcAddress, reinterpret_cast<FARPROC>(ResolveForAmdBridge), getProc);
        Log("AMDLSS5 loader import did not match; using dgVoodoo");
        return TRUE;
    }
    if (!EnterGraphicsApis()) {
        ReplaceImport(amdBridge, kAmdGetProcAddress, reinterpret_cast<FARPROC>(ResolveForAmdBridge), getProc);
        ReplaceImport(amdBridge, kAmdLoadLibrary, reinterpret_cast<FARPROC>(LoadForAmdBridge), load);
        Log("Direct3D 11 interception failed; using dgVoodoo");
        return TRUE;
    }
    create9 = amdCreate;
    Log("Installed local AMDLSS5 and dgVoodoo routes");
    return TRUE;
}
}  // namespace

extern "C" IDirect3D9* WINAPI BridgeCreate9(UINT sdkVersion) {
    InitOnceExecuteOnce(&init, Prepare, nullptr, nullptr);
    return create9 ? create9(sdkVersion) : nullptr;
}

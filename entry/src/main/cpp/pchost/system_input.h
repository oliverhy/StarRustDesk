#pragma once
#include <cstdint>

#include "desktop_guard.h"

// The host demo is compiled in exactly one mode: editor (0), attended
// desktop with a session grant (1), or attended desktop with manual ACLs (2).
bool HasScreenPermission();
bool HasControlPermission();
bool ConfigureDesktop(uint64_t epoch, int32_t display, const DesktopGuard& area);
bool PrepareDesktopPump(uint64_t epoch, bool hostFocused);
bool DesktopGrantExpired(uint64_t epoch);
int RequestSystemInput(uint64_t epoch);
int SystemInputStatus(uint64_t epoch);
bool ConfigureSystemInput(uint64_t epoch, int32_t display, int32_t window,
    int32_t left, int32_t top, int32_t right, int32_t bottom, bool textMode);
bool DispatchSystemInput(int32_t kind, int32_t value, int32_t x, int32_t y);
void CancelSystemInput(uint64_t epoch);

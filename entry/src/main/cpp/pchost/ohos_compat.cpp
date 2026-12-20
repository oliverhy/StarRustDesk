#include <cstdlib>

namespace {
using Compare = int (*)(const void*, const void*, void*);
struct SortContext {
    Compare compare;
    void* arg;
};
thread_local const SortContext* sorter = nullptr;
int CompareCurrent(const void* a, const void* b)
{
    return sorter->compare(a, b, sorter->arg);
}
} // namespace

// The transitive Zstd dictionary builder references the GNU ABI. API 20's libc
// does not export it. Keep the compatibility symbol local to this isolated HAP.
extern "C" __attribute__((visibility("hidden"))) void qsort_r(
    void* base, size_t count, size_t size, Compare compare, void* arg)
{
    if (count < 2) return;
    const SortContext context{compare, arg};
    const auto* previous = sorter;
    sorter = &context;
    std::qsort(base, count, size, CompareCurrent);
    sorter = previous;
}

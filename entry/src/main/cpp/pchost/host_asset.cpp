#include <asset/asset_api.h>
#include <cstdint>
#include <cstring>
#include <string>

namespace {
Asset_Attr Bytes(Asset_Tag tag, const uint8_t* data, size_t size)
{
    Asset_Attr a{};
    a.tag = tag;
    a.value.blob.size = static_cast<uint32_t>(size);
    a.value.blob.data = const_cast<uint8_t*>(data);
    return a;
}
Asset_Attr Number(Asset_Tag tag, uint32_t value)
{
    Asset_Attr a{};
    a.tag = tag;
    a.value.u32 = value;
    return a;
}
}

// Private namespace for the local, unlocked PC. No cloud backup or sync.
// Replace the complete versioned record atomically, never delete before save.
extern "C" int32_t pc_host_record(const uint8_t* scope, uint8_t* record, size_t size, bool save)
{
    if (!scope || !record || size == 0 || size > 512) return -1;
    std::string name = "sesame.pchost.v1.";
    name.append(reinterpret_cast<const char*>(scope), 32);
    auto alias = Bytes(ASSET_TAG_ALIAS, reinterpret_cast<const uint8_t*>(name.data()), name.size());
    if (save) {
        Asset_Attr attrs[] = { alias, Bytes(ASSET_TAG_SECRET, record, size),
            Number(ASSET_TAG_ACCESSIBILITY, ASSET_ACCESSIBILITY_DEVICE_UNLOCKED),
            Number(ASSET_TAG_SYNC_TYPE, ASSET_SYNC_TYPE_NEVER),
            Number(ASSET_TAG_CONFLICT_RESOLUTION, ASSET_CONFLICT_OVERWRITE) };
        return OH_Asset_Add(attrs, 5) == ASSET_SUCCESS ? 0 : -1;
    }
    Asset_Attr query[] = { alias, Number(ASSET_TAG_RETURN_TYPE, ASSET_RETURN_ALL) };
    Asset_ResultSet result{};
    const auto rc = OH_Asset_Query(query, 2, &result);
    if (rc == ASSET_NOT_FOUND) return 1;
    if (rc != ASSET_SUCCESS) return -1;
    int32_t status = -1;
    if (result.count == 1 && result.results) {
        const auto* raw = OH_Asset_ParseAttr(result.results, ASSET_TAG_SECRET);
        const bool legacy = raw && raw->value.blob.data && raw->value.blob.size == 186 &&
            raw->value.blob.data[0] == 1 && size == 388;
        if (raw && raw->value.blob.data && (raw->value.blob.size == size || legacy)) {
            std::memset(record, 0, size);
            std::memcpy(record, raw->value.blob.data, raw->value.blob.size);
            status = 0;
        }
    }
    OH_Asset_FreeResultSet(&result);
    return status;
}

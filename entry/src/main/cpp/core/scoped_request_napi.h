#pragma once

#include "napi/native_api.h"
#include "rustdesk_ffi.h"
#include <memory>
#include <string>
#include <vector>

// Each operation has separate Rust reservations and cancellation, but both
// use the same bounded worker, closing the queued-work cancellation race.
template<bool (*Reserve)(uint32_t), char* (*Run)(uint32_t, const char*), void (*Stop)(uint32_t), size_t Limit>
struct ScopedRequest {
    struct Work {
        uint32_t id = 0;
        napi_deferred deferred = nullptr;
        napi_async_work async = nullptr;
        std::vector<char> input;
        char* reply = nullptr;
        ~Work() {
            if (reply) rust_free_string(reply);
        }
    };

    static void Execute(napi_env, void* raw) {
        auto* job = static_cast<Work*>(raw);
        job->reply = Run(job->id, job->input.data());
    }

    static void Complete(napi_env env, napi_status status, void* raw) {
        std::unique_ptr<Work> job(static_cast<Work*>(raw));
        if (status != napi_ok) Stop(job->id);
        if (!env) return;
        napi_value result = nullptr;
        if (status == napi_ok && job->reply &&
            napi_create_string_utf8(env, job->reply, NAPI_AUTO_LENGTH, &result) == napi_ok) {
            napi_resolve_deferred(env, job->deferred, result);
        } else {
            napi_get_undefined(env, &result);
            napi_reject_deferred(env, job->deferred, result);
        }
        napi_delete_async_work(env, job->async);
    }

    static napi_value Start(napi_env env, napi_callback_info info) {
        size_t argc = 2;
        napi_value args[2] = {}, promise = nullptr, label = nullptr;
        auto job = std::make_unique<Work>();
        size_t size = 0;
        if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc != 2 ||
            napi_get_value_uint32(env, args[0], &job->id) != napi_ok || !job->id ||
            napi_get_value_string_utf8(env, args[1], nullptr, 0, &size) != napi_ok || !size || size > Limit) {
            napi_throw_type_error(env, nullptr, "Invalid request");
            return nullptr;
        }
        job->input.resize(size + 1);
        size_t copied = 0;
        if (napi_get_value_string_utf8(env, args[1], job->input.data(), job->input.size(), &copied) != napi_ok ||
            copied != size || std::char_traits<char>::length(job->input.data()) != size ||
            napi_create_string_utf8(env, "ScopedRequest", NAPI_AUTO_LENGTH, &label) != napi_ok ||
            napi_create_promise(env, &job->deferred, &promise) != napi_ok) {
            napi_throw_error(env, nullptr, "Request unavailable");
            return nullptr;
        }
        // Reserve synchronously so even work waiting in the thread pool can be cancelled.
        const bool reserved = Reserve(job->id);
        if (!reserved || napi_create_async_work(env, nullptr, label, Execute, Complete, job.get(), &job->async) != napi_ok ||
            napi_queue_async_work(env, job->async) != napi_ok) {
            if (reserved) Stop(job->id);
            if (job->async) napi_delete_async_work(env, job->async);
            napi_value none = nullptr;
            napi_get_undefined(env, &none);
            napi_reject_deferred(env, job->deferred, none);
        } else {
            job.release();
        }
        return promise;
    }

    static napi_value Cancel(napi_env env, napi_callback_info info) {
        size_t argc = 1;
        napi_value arg = nullptr, none = nullptr;
        uint32_t id = 0;
        if (napi_get_cb_info(env, info, &argc, &arg, nullptr, nullptr) == napi_ok && argc == 1 &&
            napi_get_value_uint32(env, arg, &id) == napi_ok && id != 0) {
            Stop(id);
        }
        napi_get_undefined(env, &none);
        return none;
    }
};
using oidc_proxy = ScopedRequest<rust_oidc_proxy_reserve, rust_oidc_proxy_run, rust_oidc_proxy_cancel, 192 * 1024>;
using peer_preflight = ScopedRequest<rust_peer_preflight_reserve, rust_peer_preflight_run, rust_peer_preflight_cancel, 2048>;

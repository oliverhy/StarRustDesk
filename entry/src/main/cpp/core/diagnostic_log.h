#ifndef RUSTDESK_CORE_DIAGNOSTIC_LOG_H
#define RUSTDESK_CORE_DIAGNOSTIC_LOG_H

#include <cstdint>
#include <deque>
#include <mutex>
#include <string>

// In-memory only. Callers supply elapsed time since boot and serialize access.
class FeedbackLogBuffer {
public:
    int begin(int64_t now);
    bool present() const { return start_ >= 0; }
    int remaining(int64_t now); // 0: none, -1: stopped and awaiting review, >0: recording (ms).
    void push(int64_t now, std::string line);
    std::string finish(int64_t now);
    void clear();

private:
    std::deque<std::string> lines_;
    size_t bytes_{0};
    int64_t start_{-1};
    bool stopped_{false};
};

class DiagnosticLog {
public:
    static DiagnosticLog& instance();

    void setEnabled(bool enabled);
    void initialize(const std::string& filesDirectory);
    void append(const char* level, const char* component, const std::string& message);
    std::string exportText();
    void clear();
    int beginFeedbackLog();
    int feedbackLogRemaining();
    std::string finishFeedbackLog();
    void discardFeedbackLog();

private:
    DiagnosticLog() = default;

    std::string makeLine(const char* level, const char* component, const std::string& message) const;
    std::string sanitize(const std::string& message) const;
    void appendLineLocked(const std::string& line);
    void rotateLocked();
    static std::string readFile(const std::string& path);

    std::mutex mutex_;
    std::string directory_;
    std::string currentPath_;
    std::string previousPath_;
    std::deque<std::string> pendingLines_;
    FeedbackLogBuffer feedback_;
    size_t currentBytes_{0};
    bool enabled_{false};
    bool initialized_{false};
};

#endif

#pragma once

#include <QString>

// Whether an agent's turn ended on a question to you, read from the end of its
// last reply. Port of panel/AgentQuestion.swift; keep the two in step.
namespace AgentQuestion {

inline constexpr int maxLength = 160;

// The question the reply ends on, or an empty string when it ended on
// anything else.
QString question(const QString &reply);

}

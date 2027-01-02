#pragma once

template <typename T>
class Com
{
public:
    Com() = default;
    ~Com() { if (m_ptr) m_ptr->Release(); }
    Com(const Com &) = delete;
    Com &operator=(const Com &) = delete;
    T **out() { return &m_ptr; }
    T *operator->() const { return m_ptr; }
    T *get() const { return m_ptr; }
    explicit operator bool() const { return m_ptr; }

private:
    T *m_ptr = nullptr;
};

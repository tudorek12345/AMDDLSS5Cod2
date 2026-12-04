#include <array>
#include <cstdint>
#include <cstdio>
#include <cstring>

extern "C" {
double last_observation_ms;
int evaluate_gap(std::uint64_t previous, std::uint64_t current, const void* channel, double time);
}
int main() {
    struct Case {
        std::uint64_t previous, current;
        std::uint32_t mode, flags;
        double elapsed;
        bool expected;
    };
    const Case checks[] = {
        {50,51,4,0,33,true}, {50,52,4,0,66,true}, {50,53,4,0,80,false},
        {50,49,4,0,20,false}, {50,52,4,0,101,false}, {50,52,4,0,100,true},
        {50,52,4,0,0,false}, {50,52,4,0,-1,false}, {0,2,4,0,30,false},
        {50,52,1,1,33,false}, {50,52,4,2,33,false}, {50,52,4,1,33,false},
        {50,51,1,1,200,true}, {50,51,4,0,300,true}, {50,50,4,0,32,false},
        {0xFFFFFFFFull,0x100000001ull,4,0,66,true},
    };
    for (const auto& test : checks) {
        std::array<unsigned char, 0x1a8> channel{};
        std::memcpy(channel.data()+0x9c, &test.flags, sizeof(test.flags));
        std::memcpy(channel.data()+0x100, &test.mode, sizeof(test.mode));
        last_observation_ms = 100000;
        const double now = last_observation_ms + test.elapsed;
        const bool kept = evaluate_gap(test.previous, test.current, channel.data(), now) != 0;
        if (kept != test.expected || now != last_observation_ms) return 1;
    }
    std::puts("16 frame-gap checks passed.");
}

// A panel that is only its three frames, for the test: PANEL pixels square (run.sh builds it at 480 and 720).
#pragma once
#include <Arduino.h>
namespace RgbPanel {
constexpr int WIDTH = PANEL, HEIGHT = PANEL;
bool begin(int frames = 1);
int frames(uint16_t** out, int max);
void show(const uint16_t* frame);
bool inUse(const uint16_t* frame);
uint32_t latches();
bool setRotation(int degrees);
int rotation();
void setBacklight(float v);
float backlight();
}

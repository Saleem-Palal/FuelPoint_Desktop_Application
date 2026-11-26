# ESP32 FuelPoint GPIO pin guide

This is the station harness for `ESP32_FDX_Monitor.ino`.

Never change these pins unless the user asks.

## INMP441 MEMS microphone (audio input)

| Wire | Connects to |
| --- | --- |
| VDD | 3.3 V left rail |
| GND | Ground rail |
| L/R | Ground rail |
| SD (data) | GPIO 32 |
| WS (clock) | GPIO 25 |
| SCK (bit clock) | GPIO 33 |

## MAX98357A I2S amplifier (audio output)

| Wire | Connects to |
| --- | --- |
| VIN | 5 V right rail (fed by LM2596) |
| GND | Ground rail |
| DIN (data) | GPIO 22 |
| LRC (clock) | GPIO 26 |
| BCLK (bit clock) | GPIO 27 |
| OUT+ and OUT− | 4 ohm 5 W speaker terminals, direct |

## Push-to-talk button

| Wire | Connects to |
| --- | --- |
| Leg 1 | GPIO 18 |
| Leg 2 | Ground rail |

## Telemetry and keypad relay

| Wire | Connects to |
| --- | --- |
| GPIO 16 RX | FDX TX |
| GPIO 17 TX | FDX RX |
| GPIO 4 | Keypad relay VIN |

FDX link is 4800 8N1. Do not use GPIO 1 or GPIO 3 for FDX. Those pins are the USB serial port.

## FDX reset relay

| Wire | Connects to |
| --- | --- |
| GPIO 21 | FDX reset relay VIN. VCC stays on 5 V. Idle leaves the pin disconnected. LOW for 3 seconds is a reset. Do not drive this pin high or low while idle. |

## Do not reassign

| GPIO | Use |
| --- | --- |
| 1 / 3 | USB serial (CP2102). Not FDX. |
| 5 | Buzzer already in this sketch. Not in the harness list above. Leave it. |
| 16 as a number inside the mic code | `IC_MIC_SHIFT` is a bit shift, not a GPIO. |

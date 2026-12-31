#pragma once
#include <stdint.h>

typedef void (*flo_output)(const uint8_t *_Nullable data, int32_t length);

char *_Nullable FloStart(const char *_Nonnull config);
void FloStop(void);
char *_Nullable FloCommand(const char *_Nonnull command);
void FloPacket(const uint8_t *_Nonnull data, int32_t length, flo_output _Nonnull output);
typedef void (*flo_notice)(const char *_Nonnull title, const char *_Nonnull body);
void FloNotice(flo_notice _Nonnull notice);
typedef void (*flo_wall)(const char *_Nonnull routes);
void FloWall(flo_wall _Nonnull wall);
void FloFree(char *_Nonnull text);

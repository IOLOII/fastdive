// The engine in core/, as C sees it. See core/portable/lib.rs.
#pragma once
#include <stddef.h>
#include <stdint.h>

typedef struct FdEngine FdEngine;
typedef struct FdFace FdFace;
typedef struct { double x, y; } FdPoint;
typedef struct { float eyes, joy, look_x, look_y, tilt, size, smile, mouth, red, green, blue; } FdPose;

FdEngine *fd_new(void);
void fd_free(FdEngine *e);
void fd_event(FdEngine *e, const uint8_t *json, size_t len, const uint8_t *picture, size_t picture_len);
void fd_line(FdEngine *e, const uint8_t *line, size_t len);
int32_t fd_next(FdEngine *e, const uint8_t **out, size_t *len);
int64_t fd_called(const uint8_t *text, size_t len);
_Bool fd_asks(const uint8_t *text, size_t len);
int32_t fd_objects(const uint8_t *text, size_t len);
_Bool fd_unfinished(const uint8_t *text, size_t len);
int32_t fd_nods(const uint8_t *text, size_t len);
_Bool fd_hushes(const uint8_t *text, size_t len);
_Bool fd_hindi(const uint8_t *text, size_t len);
size_t fd_shown(const uint8_t *text, size_t len, const uint8_t *ask, size_t ask_len, uint8_t *out, size_t room);
size_t fd_after_own(const uint8_t *text, size_t len, const uint8_t *own, size_t own_len);
_Bool fd_wipes(const uint8_t *text, size_t len);
uint64_t fd_glide_time(double x0, double y0, double x1, double y1);
FdPoint fd_glide(double x0, double y0, double x1, double y1, double part);
FdFace *fd_face_new(void);
FdPose fd_face_step(FdFace *f, float dt, uint32_t mood, float look_x, float look_y, float voice, float speech);

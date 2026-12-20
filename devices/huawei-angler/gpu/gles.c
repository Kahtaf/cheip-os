// SPDX-License-Identifier: MIT
// Readback only. No modeset or scanout. Require the actual A430.
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES2/gl2.h>
#include <gbm.h>
#include <xf86drm.h>
#include <xf86drmMode.h>
#include <drm_fourcc.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "failed line %d: %s\n", __LINE__, #x); return 1; } } while (0)

static GLuint shader(GLenum type, const char *src)
{
	GLuint s = glCreateShader(type);
	GLint ok = 0;
	glShaderSource(s, 1, &src, NULL);
	glCompileShader(s);
	glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
	return ok ? s : 0;
}

int main(int argc, char **argv)
{
	int kms = argc == 2 && !strcmp(argv[1], "kmsro");
	const char *path = kms ? "/dev/dri/card0" : "/dev/dri/renderD128";
	struct gbm_surface *surface = NULL;
	EGLSurface window = EGL_NO_SURFACE;
	EGLConfig config = EGL_NO_CONFIG_KHR;

	setbuf(stdout, NULL);
	alarm(15);
	printf("Testing %s\n", path);
	int fd = open(path, O_RDWR | O_CLOEXEC);
	CHECK(fd >= 0);
	drmVersionPtr v = drmGetVersion(fd);
	CHECK(v);
	printf("DRM driver=%s\n", v->name);
	CHECK(!strcmp(v->name, kms ? "simpledrm" : "msm"));
	drmFreeVersion(v);
	struct gbm_device *gbm = gbm_create_device(fd);
	CHECK(gbm);
	EGLDisplay d = eglGetPlatformDisplay(EGL_PLATFORM_GBM_KHR, gbm, NULL);
	CHECK(d != EGL_NO_DISPLAY && eglInitialize(d, NULL, NULL));
	CHECK(eglBindAPI(EGL_OPENGL_ES_API));
	if (kms) {
		const EGLint attrs[] = { EGL_SURFACE_TYPE, EGL_WINDOW_BIT,
			EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT, EGL_RED_SIZE, 8,
			EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_NONE };
		EGLConfig configs[128];
		EGLint count;
		CHECK(eglChooseConfig(d, attrs, configs, 128, &count));
		for (int i = 0; i < count; ++i) {
			EGLint format;
			CHECK(eglGetConfigAttrib(d, configs[i], EGL_NATIVE_VISUAL_ID, &format));
			if (format == GBM_FORMAT_XRGB8888) {
				config = configs[i];
				break;
			}
		}
		CHECK(config != EGL_NO_CONFIG_KHR);
		surface = gbm_surface_create(gbm, 720, 1280, GBM_FORMAT_XRGB8888,
					     GBM_BO_USE_RENDERING | GBM_BO_USE_SCANOUT);
		CHECK(surface);
		window = eglCreateWindowSurface(d, config, (EGLNativeWindowType)surface, NULL);
		CHECK(window != EGL_NO_SURFACE);
	}
	const EGLint attr[] = { EGL_CONTEXT_CLIENT_VERSION, 2, EGL_NONE };
	EGLContext ctx = eglCreateContext(d, config, EGL_NO_CONTEXT, attr);
	CHECK(ctx != EGL_NO_CONTEXT);
	CHECK(eglMakeCurrent(d, window, window, ctx));
	const char *name = (const char *)glGetString(GL_RENDERER);
	printf("GL_RENDERER=%s\n", name ? name : "unknown");
	CHECK(name && (strstr(name, "FD430") || strstr(name, "Adreno (TM) 430") || strstr(name, "Adreno 430")));

	if (!kms) {
		GLuint fbo, tex;
		glGenFramebuffers(1, &fbo);
		glBindFramebuffer(GL_FRAMEBUFFER, fbo);
		glGenTextures(1, &tex);
		glBindTexture(GL_TEXTURE_2D, tex);
		glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, 16, 16, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
		glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, tex, 0);
		CHECK(glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE);
	}
	GLuint vs = shader(GL_VERTEX_SHADER, "attribute vec2 p; void main(){gl_Position=vec4(p,0.,1.);}");
	GLuint fs = shader(GL_FRAGMENT_SHADER, "precision mediump float; void main(){gl_FragColor=vec4(0.,1.,0.,1.);}");
	CHECK(vs && fs);
	GLuint prog = glCreateProgram();
	glAttachShader(prog, vs);
	glAttachShader(prog, fs);
	glBindAttribLocation(prog, 0, "p");
	glLinkProgram(prog);
	GLint linked;
	glGetProgramiv(prog, GL_LINK_STATUS, &linked);
	CHECK(linked);
	glUseProgram(prog);
	const GLfloat p[] = {-1,-1, 1,-1, -1,1};
	glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, p);
	glEnableVertexAttribArray(0);
	glViewport(0, 0, 16, 16);
	glClearColor(1,0,0,1);
	glClear(GL_COLOR_BUFFER_BIT);
	glDrawArrays(GL_TRIANGLES, 0, 3);
	GLubyte a[4], b[4];
	glReadPixels(2,2,1,1,GL_RGBA,GL_UNSIGNED_BYTE,a);
	glReadPixels(13,13,1,1,GL_RGBA,GL_UNSIGNED_BYTE,b);
	CHECK(glGetError() == GL_NO_ERROR);
	CHECK(!memcmp(a, (GLubyte[]){0,255,0,255}, 4));
	CHECK(!memcmp(b, (GLubyte[]){255,0,0,255}, 4));
	if (kms) {
		CHECK(eglSwapBuffers(d, window));
		struct gbm_bo *bo = gbm_surface_lock_front_buffer(surface);
		CHECK(bo && gbm_bo_get_plane_count(bo) == 1);
		uint32_t handles[4] = { gbm_bo_get_handle_for_plane(bo, 0).u32 };
		uint32_t pitches[4] = { gbm_bo_get_stride_for_plane(bo, 0) };
		uint32_t offsets[4] = { gbm_bo_get_offset(bo, 0) };
		uint32_t fb;
		CHECK(gbm_bo_get_format(bo) == DRM_FORMAT_XRGB8888);
		CHECK(!drmModeAddFB2(fd, 720, 1280, DRM_FORMAT_XRGB8888,
				     handles, pitches, offsets, &fb, 0));
		CHECK(!drmModeRmFB(fd, fb));
		gbm_surface_release_buffer(surface, bo);
	}
	eglMakeCurrent(d, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
	eglDestroyContext(d, ctx);
	if (kms) {
		eglDestroySurface(d, window);
		gbm_surface_destroy(surface);
	}
	eglTerminate(d);
	gbm_device_destroy(gbm);
	close(fd);
	puts(kms ? "PASS KMSRO triangle and simpledrm framebuffer" :
	     "PASS GLES2 triangle and background readback");
	return 0;
}

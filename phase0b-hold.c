// Holds DRM nodes open the way aquamarine 0.16 does for a secondary GPU with
// no outputs. Never creates EGL/GBM/dumb buffers.
//
//   phase0b-hold NODE [kms]   open NODE; "kms": keep DRM master, set client caps
//                             and enumerate resources, planes and connectors
//
// Without "kms", master is dropped if we happened to get it (like Hyprland's
// lease fd). Prints "ready ..." and then holds the fd until killed.
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <xf86drm.h>
#include <xf86drmMode.h>

int main(int argc, char** argv) {
    if (argc < 2)
        return 2;
    int fd = open(argv[1], O_RDWR | O_CLOEXEC);
    if (fd < 0) {
        perror(argv[1]);
        return 1;
    }

    const int kms = argc > 2 && !strcmp(argv[2], "kms");
    int       connected = 0, connectors = 0;
    if (kms) {
        if (!drmIsMaster(fd)) {
            fprintf(stderr, "%s: not DRM master, another process has it\n", argv[1]);
            return 1;
        }
        drmSetClientCap(fd, DRM_CLIENT_CAP_UNIVERSAL_PLANES, 1);
        drmSetClientCap(fd, DRM_CLIENT_CAP_ATOMIC, 1);
        drmModeRes* res = drmModeGetResources(fd);
        if (!res) {
            perror("drmModeGetResources");
            return 1;
        }
        drmModePlaneRes* planes = drmModeGetPlaneResources(fd);
        for (uint32_t i = 0; planes && i < planes->count_planes; i++)
            drmModeFreePlane(drmModeGetPlane(fd, planes->planes[i]));
        drmModeFreePlaneResources(planes);
        for (int i = 0; i < res->count_connectors; i++) {
            drmModeConnector* c = drmModeGetConnector(fd, res->connectors[i]);
            if (!c)
                continue;
            connectors++;
            connected += c->connection == DRM_MODE_CONNECTED;
            drmModeFreeConnector(c);
        }
        drmModeFreeResources(res);
    } else if (drmGetNodeTypeFromFd(fd) == DRM_NODE_PRIMARY && drmIsMaster(fd))
        drmDropMaster(fd);

    printf("ready %s master=%d connectors=%d connected=%d\n", argv[1], drmIsMaster(fd), connectors, connected);
    fflush(stdout);
    for (;;)
        pause();
}

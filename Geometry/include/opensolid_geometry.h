#ifndef OPENSOLID_GEOMETRY_H
#define OPENSOLID_GEOMETRY_H

#include <stddef.h>
#include <stdint.h>

#if defined(__cplusplus)
extern "C" {
#endif

typedef enum OSGeometryPlane {
    OS_GEOMETRY_FRONT = 0,
    OS_GEOMETRY_TOP = 1,
    OS_GEOMETRY_RIGHT = 2
} OSGeometryPlane;

typedef enum OSGeometryProfile {
    OS_GEOMETRY_RECTANGLE = 0,
    OS_GEOMETRY_CIRCLE = 1,
    OS_GEOMETRY_POLYGON = 2,
    OS_GEOMETRY_REGULAR_POLYGON = 3,
    OS_GEOMETRY_INSCRIBED_POLYGON = 4,
    OS_GEOMETRY_SLOT = 5
} OSGeometryProfile;

typedef enum OSGeometryRevolutionAxis {
    OS_GEOMETRY_REVOLUTION_HORIZONTAL = 0,
    OS_GEOMETRY_REVOLUTION_VERTICAL = 1
} OSGeometryRevolutionAxis;

typedef enum OSGeometryLinearAxis {
    OS_GEOMETRY_AXIS_X = 0,
    OS_GEOMETRY_AXIS_Y = 1,
    OS_GEOMETRY_AXIS_Z = 2
} OSGeometryLinearAxis;

typedef struct OSGeometryMesh {
    double *positions;
    double *normals;
    uint32_t *indices;
    size_t vertex_count;
    size_t index_count;
    double *edge_positions;
    size_t edge_vertex_count;
    double volume;
    double *vertex_positions;
    size_t topology_vertex_count;
    uint32_t *edge_ids; /* edge_vertex_count / 2 entries */
    uint32_t *triangle_face_ids; /* index_count / 3 entries; transient mesh face IDs */
} OSGeometryMesh;

int32_t os_geometry_build_extrusion(
    int32_t plane,
    int32_t profile,
    int32_t polygon_sides,
    double start_u,
    double start_v,
    double end_u,
    double end_v,
    double depth,
    double linear_deflection,
    OSGeometryMesh *output,
    char *error_message,
    size_t error_capacity
);

int32_t os_geometry_build_revolution(
    int32_t plane,
    int32_t profile,
    int32_t polygon_sides,
    double start_u,
    double start_v,
    double end_u,
    double end_v,
    int32_t axis,
    double linear_deflection,
    OSGeometryMesh *output,
    char *error_message,
    size_t error_capacity
);

int32_t os_geometry_build_cut_extrusion(
    int32_t plane,
    int32_t base_profile,
    int32_t base_polygon_sides,
    double base_start_u,
    double base_start_v,
    double base_end_u,
    double base_end_v,
    double base_depth,
    int32_t cut_profile,
    int32_t cut_polygon_sides,
    double cut_start_u,
    double cut_start_v,
    double cut_end_u,
    double cut_end_v,
    double cut_depth,
    double linear_deflection,
    OSGeometryMesh *output,
    char *error_message,
    size_t error_capacity
);

int32_t os_geometry_build_revolved_cut(
    int32_t plane,
    int32_t base_profile,
    int32_t base_polygon_sides,
    double base_start_u,
    double base_start_v,
    double base_end_u,
    double base_end_v,
    double base_depth,
    int32_t cut_profile,
    int32_t cut_polygon_sides,
    double cut_start_u,
    double cut_start_v,
    double cut_end_u,
    double cut_end_v,
    int32_t axis,
    double linear_deflection,
    OSGeometryMesh *output,
    char *error_message,
    size_t error_capacity
);

int32_t os_geometry_build_linear_pattern(
    int32_t plane,
    int32_t profile,
    int32_t polygon_sides,
    double start_u,
    double start_v,
    double end_u,
    double end_v,
    double depth,
    int32_t axis,
    int32_t instance_count,
    double spacing,
    double linear_deflection,
    OSGeometryMesh *output,
    char *error_message,
    size_t error_capacity
);

/* Parameter ABI v1: each feature contains 33 doubles, followed by four hole values
   when modifier_kind=3. Indices: kind(0 extrude/1 revolve), plane, profile, sides,
   start_u,start_v,end_u,end_v,depth,second_depth,start_offset,reversed,midplane,
   revolution_axis,angle_degrees,second_angle,wall_thickness,cap_thickness,through_all,
   from_base_end,custom_support,origin[3],u[3],v[3],normal[3].
   modifier_kind: 0 none, 1 cut, 2 array([axis,count,spacing] or [axis,count,spacing,sign,axis2,count2,spacing2,sign2]), 3 holes (37 doubles
   per position; appended values: type,head_diameter,head_depth,countersink_angle),
   4 ordered records [kind,count,payload...], 5 additive profile (33 doubles).
   Ordered records accept kinds 1,2,3,5; nested history records are rejected.
   Every call rebuilds and validates exact B-Rep before returning a display mesh. */
int32_t os_geometry_build_features(const double *base, size_t base_count,
    const double *modifier, size_t modifier_count, int32_t modifier_kind,
    double linear_deflection, OSGeometryMesh *output, char *error_message, size_t error_capacity);

void os_geometry_mesh_free(OSGeometryMesh *mesh);
const char *os_geometry_version(void);

#if defined(__cplusplus)
}
#endif

#endif

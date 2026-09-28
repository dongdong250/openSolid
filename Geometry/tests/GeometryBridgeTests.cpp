#include "opensolid_geometry.h"

#include <cmath>
#include <array>
#include <vector>
#include <algorithm>
#include <cstdlib>
#include <iostream>
#include <string>

namespace {

void require(bool condition, const std::string &message) {
    if (!condition) {
        std::cerr << "FAIL: " << message << '\n';
        std::exit(1);
    }
}

OSGeometryMesh build(int32_t plane, int32_t profile, double u0, double v0, double u1, double v1, double depth) {
    OSGeometryMesh mesh{};
    char error[256]{};
    const auto status = os_geometry_build_extrusion(plane, profile, 0, u0, v0, u1, v1, depth, 0.01, &mesh, error, sizeof(error));
    require(status == 0, std::string("构建几何失败：") + error);
    require(mesh.positions != nullptr && mesh.normals != nullptr && mesh.indices != nullptr, "三角网格缓冲区缺失");
    require(mesh.vertex_count > 0 && mesh.index_count > 0 && mesh.index_count % 3 == 0, "三角网格数量无效");
    require(mesh.edge_positions != nullptr && mesh.edge_vertex_count > 0, "实体边线缓冲区缺失");
    for (size_t i = 0; i < mesh.index_count; ++i) require(mesh.indices[i] < mesh.vertex_count, "三角索引越界");
    for (size_t i = 0; i < mesh.vertex_count; ++i) {
        const double nx = mesh.normals[i * 3];
        const double ny = mesh.normals[i * 3 + 1];
        const double nz = mesh.normals[i * 3 + 2];
        require(std::isfinite(nx + ny + nz), "法线含非有限数");
        require(std::abs(std::sqrt(nx * nx + ny * ny + nz * nz) - 1.0) < 1e-9, "法线未归一化");
    }
    require(mesh.volume > 0, "实体体积必须为正");
    return mesh;
}

void testRectanglesAndCirclesOnEveryPlane() {
    for (int32_t plane = OS_GEOMETRY_FRONT; plane <= OS_GEOMETRY_RIGHT; ++plane) {
        auto rectangle = build(plane, OS_GEOMETRY_RECTANGLE, -2, -1, 2, 1, 3);
        require(std::abs(rectangle.volume - 24.0) < 1e-6, "矩形拉伸体积不符");
        os_geometry_mesh_free(&rectangle);

        auto circle = build(plane, OS_GEOMETRY_CIRCLE, 0, 0, 1, 0, 2);
        require(std::abs(circle.volume - 2.0 * std::acos(-1.0)) < 0.02, "圆形拉伸体积不符");
        os_geometry_mesh_free(&circle);
    }
}

void testPolygonExtrusionOnEveryPlane() {
    constexpr int32_t sides = 5;
    const double expected = (static_cast<double>(sides) / 2.0) * 2.0 * 1.0 *
        std::sin(2.0 * std::acos(-1.0) / sides) * 3.0;
    for (int32_t plane = OS_GEOMETRY_FRONT; plane <= OS_GEOMETRY_RIGHT; ++plane) {
        OSGeometryMesh mesh{};
        char error[256]{};
        const auto status = os_geometry_build_extrusion(
            plane, OS_GEOMETRY_POLYGON, sides, -2, -1, 2, 1, 3, 0.01,
            &mesh, error, sizeof(error));
        require(status == 0, std::string("多边形拉伸失败：") + error);
        require(std::abs(mesh.volume - expected) < 1e-6, "多边形拉伸体积不符");
        require(mesh.index_count > 0 && mesh.index_count % 3 == 0, "多边形三角网格无效");
        os_geometry_mesh_free(&mesh);
    }
}

void testSlotExtrusion() {
    auto makeSlot=[](bool curved) {
        std::array<double,36> p{};
        p[0]=0; p[1]=OS_GEOMETRY_FRONT; p[2]=OS_GEOMETRY_SLOT; p[3]=1;
        p[4]=curved ? 2 : -1; p[5]=0;
        p[6]=curved ? 0 : 1; p[7]=curved ? 2 : 0;
        p[8]=2; p[13]=OS_GEOMETRY_REVOLUTION_VERTICAL; p[14]=360;
        if (curved) { p[33]=0; p[34]=0; p[35]=std::acos(-1.0)/2; }
        return p;
    };
    for (bool curved : {false,true}) {
        auto parameters=makeSlot(curved);
        OSGeometryMesh mesh{}; char error[256]{};
        require(os_geometry_build_features(parameters.data(),parameters.size(),nullptr,0,0,0.01,&mesh,error,sizeof(error)) == 0,
                std::string("槽口拉伸失败：")+error);
        const double expected=curved ? 2*(std::acos(-1.0)+std::acos(-1.0)/4) : 2*(2+std::acos(-1.0)/4);
        require(std::abs(mesh.volume-expected)<0.03,"槽口拉伸体积不符");
        os_geometry_mesh_free(&mesh);
    }
    auto shortParameters=makeSlot(false);
    OSGeometryMesh invalid{}; char error[256]{};
    require(os_geometry_build_features(shortParameters.data(),33,nullptr,0,0,0.01,&invalid,error,sizeof(error)) != 0,
            "缺少槽口扩展参数时必须拒绝构建");
    os_geometry_mesh_free(&invalid);
}

void testInvalidProfilesAndDepth() {
    OSGeometryMesh mesh{};
    char error[256]{};
    require(os_geometry_build_extrusion(OS_GEOMETRY_FRONT, OS_GEOMETRY_RECTANGLE, 0, 1, 1, 1, 2, 1, 0.01, &mesh, error, sizeof(error)) != 0,
            "退化矩形应返回错误");
    require(std::string(error).find("轮廓") != std::string::npos, "退化矩形应返回可读错误");
    require(mesh.positions == nullptr, "失败时不得泄漏部分网格");
    require(os_geometry_build_extrusion(OS_GEOMETRY_FRONT, OS_GEOMETRY_CIRCLE, 0, 0, 0, 1, 0, 0, 0.01, &mesh, error, sizeof(error)) != 0,
            "零深度应返回错误");
    require(os_geometry_build_extrusion(99, OS_GEOMETRY_RECTANGLE, 0, 0, 0, 1, 1, 1, 0.01, &mesh, error, sizeof(error)) != 0,
            "未知平面应返回错误");
}

void testRevolutionsOnEveryPlane() {
    for (int32_t plane = OS_GEOMETRY_FRONT; plane <= OS_GEOMETRY_RIGHT; ++plane) {
        OSGeometryMesh mesh{};
        char error[256]{};
        const auto status = os_geometry_build_revolution(
            plane, OS_GEOMETRY_RECTANGLE, 0, 1, -1, 2, 1,
            OS_GEOMETRY_REVOLUTION_VERTICAL, 0.01, &mesh, error, sizeof(error));
        require(status == 0, std::string("旋转矩形失败：") + error);
        require(std::abs(mesh.volume - 6.0 * std::acos(-1.0)) < 1e-6, "旋转矩形体积不符");
        require(mesh.index_count > 0 && mesh.index_count % 3 == 0, "旋转结果三角网格无效");
        for (size_t i = 0; i < mesh.index_count; ++i) require(mesh.indices[i] < mesh.vertex_count, "旋转结果三角索引越界");
        os_geometry_mesh_free(&mesh);

        const auto circleStatus = os_geometry_build_revolution(
            plane, OS_GEOMETRY_CIRCLE, 0, 2, 0, 2.5, 0,
            OS_GEOMETRY_REVOLUTION_VERTICAL, 0.01, &mesh, error, sizeof(error));
        require(circleStatus == 0, std::string("旋转圆形失败：") + error);
        require(std::abs(mesh.volume - std::acos(-1.0) * std::acos(-1.0)) < 0.02, "旋转圆形环体积不符");
        os_geometry_mesh_free(&mesh);
    }
}

void testInvalidRevolutionProfileAndAxis() {
    OSGeometryMesh mesh{};
    char error[256]{};
    require(os_geometry_build_revolution(
                OS_GEOMETRY_FRONT, OS_GEOMETRY_RECTANGLE, 0, -1, -1, 1, 1,
                OS_GEOMETRY_REVOLUTION_VERTICAL, 0.01, &mesh, error, sizeof(error)) != 0,
            "跨越旋转轴的轮廓应返回错误");
    require(mesh.positions == nullptr, "旋转失败时不得泄漏部分网格");
    require(os_geometry_build_revolution(
                OS_GEOMETRY_FRONT, OS_GEOMETRY_RECTANGLE, 0, 1, -1, 2, 1,
                99, 0.01, &mesh, error, sizeof(error)) != 0,
            "未知旋转轴应返回错误");
}

void testExtrudedCutOnEveryPlane() {
    for (int32_t plane = OS_GEOMETRY_FRONT; plane <= OS_GEOMETRY_RIGHT; ++plane) {
        OSGeometryMesh mesh{};
        char error[256]{};
        const auto status = os_geometry_build_cut_extrusion(
            plane,
            OS_GEOMETRY_RECTANGLE, 0, -2, -2, 2, 2, 3,
            OS_GEOMETRY_RECTANGLE, 0, -1, -1, 1, 1, 1,
            0.01, &mesh, error, sizeof(error));
        require(status == 0, std::string("拉伸切除失败：") + error);
        require(mesh.volume > 0 && std::abs(mesh.volume - 44.0) < 1e-6, "拉伸切除体积不符");
        require(mesh.positions != nullptr && mesh.normals != nullptr && mesh.indices != nullptr, "切除结果网格缓冲区缺失");
        require(mesh.vertex_count > 0 && mesh.index_count > 0 && mesh.index_count % 3 == 0, "切除结果网格无效");
        for (size_t i = 0; i < mesh.index_count; ++i) require(mesh.indices[i] < mesh.vertex_count, "切除结果三角索引越界");
        for (size_t i = 0; i < mesh.vertex_count; ++i) {
            const double nx = mesh.normals[i * 3];
            const double ny = mesh.normals[i * 3 + 1];
            const double nz = mesh.normals[i * 3 + 2];
            require(std::isfinite(nx + ny + nz), "切除结果法线含非有限数");
            require(std::abs(std::sqrt(nx * nx + ny * ny + nz * nz) - 1.0) < 1e-9, "切除结果法线未归一化");
        }
        os_geometry_mesh_free(&mesh);
    }
}

void testInvalidCutDepthAndDisjointProfile() {
    OSGeometryMesh mesh{};
    char error[256]{};
    require(os_geometry_build_cut_extrusion(
                OS_GEOMETRY_FRONT,
                OS_GEOMETRY_RECTANGLE, 0, -2, -2, 2, 2, 3,
                OS_GEOMETRY_CIRCLE, 0, 0, 0, 1, 0, 0,
                0.01, &mesh, error, sizeof(error)) != 0,
            "零切除深度应返回错误");
    require(mesh.positions == nullptr, "切除失败时不得泄漏部分网格");
    require(os_geometry_build_cut_extrusion(
                OS_GEOMETRY_FRONT,
                OS_GEOMETRY_RECTANGLE, 0, -2, -2, 2, 2, 3,
                OS_GEOMETRY_CIRCLE, 0, 10, 10, 11, 10, 1,
                0.01, &mesh, error, sizeof(error)) != 0,
            "与实体不相交的切除轮廓应返回错误");
}

void testRevolvedCut() {
    OSGeometryMesh mesh{};
    char error[256]{};
    const auto status = os_geometry_build_revolved_cut(
        OS_GEOMETRY_FRONT,
        OS_GEOMETRY_RECTANGLE, 0, -2, -2, 2, 2, 3,
        OS_GEOMETRY_CIRCLE, 0, 1, 0, 1.5, 0,
        OS_GEOMETRY_REVOLUTION_VERTICAL, 0.01,
        &mesh, error, sizeof(error));
    require(status == 0, std::string("旋转切除失败：") + error);
    require(mesh.volume > 0 && mesh.volume < 48.0, "旋转切除应减少基体体积");
    require(mesh.index_count > 0 && mesh.index_count % 3 == 0, "旋转切除三角网格无效");
    for (size_t index = 0; index < mesh.index_count; ++index) {
        require(mesh.indices[index] < mesh.vertex_count, "旋转切除三角索引越界");
    }
    os_geometry_mesh_free(&mesh);
}

void testLinearPatternOnEveryAxis() {
    for (int32_t axis = OS_GEOMETRY_AXIS_X; axis <= OS_GEOMETRY_AXIS_Z; ++axis) {
        OSGeometryMesh mesh{};
        char error[256]{};
        const auto status = os_geometry_build_linear_pattern(
            OS_GEOMETRY_FRONT, OS_GEOMETRY_RECTANGLE, 0,
            -1, -1, 1, 1, 3,
            axis, 3, 5, 0.01, &mesh, error, sizeof(error));
        require(status == 0, std::string("线性阵列失败：") + error);
        require(std::abs(mesh.volume - 36.0) < 1e-6, "线性阵列实例体积之和不符");
        require(mesh.index_count > 0 && mesh.index_count % 3 == 0, "线性阵列三角网格无效");
        for (size_t index = 0; index < mesh.index_count; ++index) {
            require(mesh.indices[index] < mesh.vertex_count, "线性阵列三角索引越界");
        }
        os_geometry_mesh_free(&mesh);
    }
}

void testRegularPolygonProfiles() {
    const double pi = std::acos(-1.0);
    for (int32_t plane = 0; plane < 3; ++plane) {
        for (int32_t sides : {3, 6, 40}) {
            for (int32_t profile : {OS_GEOMETRY_REGULAR_POLYGON, OS_GEOMETRY_INSCRIBED_POLYGON}) {
                const double angle = pi/7;
                const double radius = profile == OS_GEOMETRY_INSCRIBED_POLYGON ? 1/std::cos(pi/sides) : 1;
                const double area = sides*radius*radius*std::sin(2*pi/sides)/2;
                OSGeometryMesh mesh{};
                char error[256]{};
                auto status = os_geometry_build_extrusion(plane,profile,sides,4,2,4+std::cos(angle),2+std::sin(angle),3,0.01,&mesh,error,sizeof(error));
                require(status == 0,std::string("正多边形拉伸失败：")+error);
                require(std::abs(mesh.volume-area*3) < 1e-6,"正多边形角度／定义圆拉伸体积不符");
                os_geometry_mesh_free(&mesh);
                status = os_geometry_build_revolution(plane,profile,sides,4,2,4+std::cos(angle),2+std::sin(angle),OS_GEOMETRY_REVOLUTION_VERTICAL,0.01,&mesh,error,sizeof(error));
                require(status == 0,std::string("正多边形旋转失败：")+error);
                require(std::abs(mesh.volume-area*8*pi) < 1e-5,"正多边形旋转体积不符");
                os_geometry_mesh_free(&mesh);
                status = os_geometry_build_cut_extrusion(plane,OS_GEOMETRY_RECTANGLE,0,-3,-3,3,3,3,profile,sides,0,0,std::cos(angle),std::sin(angle),2,0.01,&mesh,error,sizeof(error));
                require(status == 0,std::string("正多边形切除失败：")+error);
                require(std::abs(mesh.volume-(108-area*2)) < 1e-6,"正多边形切除体积不符");
                os_geometry_mesh_free(&mesh);
            }
        }
    }
    for (int32_t sides : {2, 41}) {
        OSGeometryMesh mesh{}; char error[256]{};
        require(os_geometry_build_extrusion(0,OS_GEOMETRY_REGULAR_POLYGON,sides,0,0,1,0,1,0.01,&mesh,error,sizeof(error)) != 0,"非法边数应被拒绝");
        os_geometry_mesh_free(&mesh);
    }
}

void testParametricFeatures() {
    using Parameters=std::array<double,33>;
    Parameters base{};
    base[1]=OS_GEOMETRY_FRONT; base[2]=OS_GEOMETRY_RECTANGLE; base[3]=4;
    base[4]=-2; base[5]=-2; base[6]=2; base[7]=2; base[8]=2; base[13]=OS_GEOMETRY_REVOLUTION_VERTICAL; base[14]=360;
    auto buildFeature=[&](const Parameters &p,const std::vector<double> &m={},int kind=0) {
        OSGeometryMesh mesh{}; char error[512]{};
        require(os_geometry_build_features(p.data(),p.size(),m.data(),m.size(),kind,0.01,&mesh,error,sizeof(error)) == 0,std::string("参数化特征失败：")+error);
        return mesh;
    };
    auto checkVolume=[&](const Parameters &p,double expected) {
        auto mesh=buildFeature(p); require(std::abs(mesh.volume-expected)<1e-6,"参数化特征体积错误"); os_geometry_mesh_free(&mesh);
    };
    checkVolume(base,32);
    auto reverse=base; reverse[11]=1;
    auto reversedMesh=buildFeature(reverse);
    for (size_t i=0;i<reversedMesh.vertex_count;++i) require(reversedMesh.positions[i*3+1]<=1e-6,"反向拉伸位于错误一侧");
    os_geometry_mesh_free(&reversedMesh);
    auto symmetric=base; symmetric[12]=1;
    auto mesh=buildFeature(symmetric);
    double minY=1e9,maxY=-1e9;
    for (size_t i=0;i<mesh.vertex_count;++i) { minY=std::min(minY,mesh.positions[i*3+1]); maxY=std::max(maxY,mesh.positions[i*3+1]); }
    require(std::abs(minY+1)<1e-6 && std::abs(maxY-1)<1e-6,"中面拉伸范围错误"); os_geometry_mesh_free(&mesh);
    auto dual=base; dual[9]=1; dual[10]=0.5; checkVolume(dual,48);
    auto thin=base; thin[16]=0.25; checkVolume(thin,(16-3.5*3.5)*2);
    auto capped=thin; capped[17]=0.1; checkVolume(capped,32-3.5*3.5*1.8);
    auto circle=base; circle[2]=OS_GEOMETRY_CIRCLE; circle[4]=0; circle[5]=0; circle[6]=1; circle[7]=0; circle[16]=0.2;
    const double pi=std::acos(-1.0); checkVolume(circle,pi*(1-0.8*0.8)*2);
    for (int plane : {0,1,2}) {
        auto revolve=base; revolve[0]=1; revolve[1]=plane; revolve[4]=2; revolve[5]=0; revolve[6]=3; revolve[7]=1; revolve[14]=90;
        checkVolume(revolve,5*pi/4);
        revolve[11]=1; revolve[15]=90; checkVolume(revolve,5*pi/2);
    }
    auto cut=circle; cut[16]=0; cut[6]=0.2; cut[8]=0.5; cut[11]=1; cut[19]=1;
    mesh=buildFeature(base,std::vector<double>(cut.begin(),cut.end()),1);
    require(std::abs(mesh.volume-(32-pi*0.04*0.5))<1e-6,"盲孔切除体积错误"); os_geometry_mesh_free(&mesh);
    cut[18]=1;
    mesh=buildFeature(base,std::vector<double>(cut.begin(),cut.end()),1);
    require(std::abs(mesh.volume-(32-pi*0.04*2))<1e-6,"贯穿切除体积错误"); os_geometry_mesh_free(&mesh);
    // A hole sketch placed on the actual upper solid face, independent of the base sketch.
    cut[19]=0; cut[20]=1; cut[22]=2; cut[24]=1; cut[29]=1; cut[31]=1;
    auto hole=[&](double u,double type) {
        auto p=cut; p[4]=u; p[6]=u+0.2;
        std::vector<double> data(p.begin(),p.end());
        data.insert(data.end(),{type,0.8,0.3,90}); return data;
    };
    auto holes=hole(-0.6,0),second=hole(0.6,0); holes.insert(holes.end(),second.begin(),second.end());
    mesh=buildFeature(base,holes,3); require(std::abs(mesh.volume-(32-2*pi*0.04*2))<1e-6,"多位置孔体积错误"); os_geometry_mesh_free(&mesh);
    mesh=buildFeature(base,hole(0,1),3); require(std::abs(mesh.volume-(32-pi*0.04*2-pi*(0.16-0.04)*0.3))<1e-6,"柱形沉头体积错误"); os_geometry_mesh_free(&mesh);
    mesh=buildFeature(base,hole(0,2),3); require(std::abs(mesh.volume-(32-pi*0.04*2-pi*0.2*(0.16+0.08-0.08)/3))<1e-6,"锥形沉头体积错误"); os_geometry_mesh_free(&mesh);
    mesh=buildFeature(reverse,{0,3,5},2); require(std::abs(mesh.volume-96)<1e-6,"参数化基体阵列体积错误"); os_geometry_mesh_free(&mesh);
    mesh=buildFeature(base,{0,3,5,-1,2,2,6,1},2); require(std::abs(mesh.volume-192)<1e-6,"双向阵列体积错误"); os_geometry_mesh_free(&mesh);
    // Thin regular polygon offsets preserve exact distance to its sides.
    auto polygon=base; polygon[2]=OS_GEOMETRY_REGULAR_POLYGON; polygon[3]=6; polygon[4]=0; polygon[5]=0; polygon[6]=1; polygon[7]=0; polygon[16]=0.1;
    const double innerRadius=1-0.1/std::cos(pi/6);
    checkVolume(polygon,3*std::sin(pi/3)*(1-innerRadius*innerRadius)*2);
    // A cutting sketch on a perpendicular face is independent of the base plane.
    auto side=cut; side[18]=1; side[20]=1; side[21]=2; side[22]=0; side[23]=0;
    side[24]=0; side[25]=1; side[26]=0; side[27]=0; side[28]=0; side[29]=1; side[30]=1; side[31]=0; side[32]=0;
    side[4]=1; side[5]=0; side[6]=1.2; side[7]=0;
    mesh=buildFeature(base,std::vector<double>(side.begin(),side.end()),1);
    require(std::abs(mesh.volume-(32-pi*0.04*4))<1e-6,"垂直实体面切除体积错误"); os_geometry_mesh_free(&mesh);
    for (auto invalid : {base,thin}) {
        invalid[8]=-1; char error[512]{}; OSGeometryMesh failed{};
        require(os_geometry_build_features(invalid.data(),33,nullptr,0,0,0.01,&failed,error,sizeof(error)) != 0,"负深度应拒绝"); os_geometry_mesh_free(&failed);
    }
    auto oversized=thin; oversized[16]=3; char error[512]{}; OSGeometryMesh failed{};
    require(os_geometry_build_features(oversized.data(),33,nullptr,0,0,0.01,&failed,error,sizeof(error)) != 0,"过大薄壁应拒绝"); os_geometry_mesh_free(&failed);
    auto invalidAngle=base; invalidAngle[0]=1; invalidAngle[4]=2; invalidAngle[6]=3; invalidAngle[14]=300; invalidAngle[15]=90;
    require(os_geometry_build_features(invalidAngle.data(),33,nullptr,0,0,0.01,&failed,error,sizeof(error)) != 0,"超 360° 应拒绝"); os_geometry_mesh_free(&failed);
}

} // namespace

int main() {
    testParametricFeatures();
    testRectanglesAndCirclesOnEveryPlane();
    testPolygonExtrusionOnEveryPlane();
    testSlotExtrusion();
    testRegularPolygonProfiles();
    testInvalidProfilesAndDepth();
    testRevolutionsOnEveryPlane();
    testInvalidRevolutionProfileAndAxis();
    testExtrudedCutOnEveryPlane();
    testInvalidCutDepthAndDisjointProfile();
    testRevolvedCut();
    testLinearPatternOnEveryAxis();
    std::cout << "GeometryBridgeTests passed with " << os_geometry_version() << '\n';
    return 0;
}

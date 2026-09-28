#include "opensolid_geometry.h"

#include <BRepAlgoAPI_Cut.hxx>
#include <BRepAlgoAPI_Fuse.hxx>
#include <functional>
#include <BRepAdaptor_Curve.hxx>
#include <BRepAdaptor_Surface.hxx>
#include <BRep_Builder.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_MakePolygon.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepBuilderAPI_Transform.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepGProp.hxx>
#include <BRepMesh_IncrementalMesh.hxx>
#include <BRepPrimAPI_MakePrism.hxx>
#include <BRepPrimAPI_MakeCone.hxx>
#include <BRepBndLib.hxx>
#include <Bnd_Box.hxx>
#include <BRepPrimAPI_MakeRevol.hxx>
#include <BRep_Tool.hxx>
#include <GCPnts_QuasiUniformDeflection.hxx>
#include <GProp_GProps.hxx>
#include <Poly_Triangulation.hxx>
#include <Standard_Failure.hxx>
#include <TopExp_Explorer.hxx>
#include <TopExp.hxx>
#include <TopTools_IndexedMapOfShape.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Compound.hxx>
#include <TopoDS_Edge.hxx>
#include <TopoDS_Face.hxx>
#include <TopoDS_Shape.hxx>
#include <gp_Ax2.hxx>
#include <gp_Ax1.hxx>
#include <gp_Circ.hxx>
#include <gp_Dir.hxx>
#include <gp_Pnt.hxx>
#include <gp_Trsf.hxx>
#include <gp_Vec.hxx>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <exception>
#include <limits>
#include <string>
#include <stdexcept>
#include <vector>

namespace {

struct PlaneFrame {
    gp_Dir normal;
    gp_Dir xDirection;
    gp_Vec extrusion;
};

PlaneFrame frameFor(int32_t plane) {
    switch (plane) {
        case OS_GEOMETRY_FRONT:
            return {gp_Dir(0, -1, 0), gp_Dir(1, 0, 0), gp_Vec(0, 1, 0)};
        case OS_GEOMETRY_TOP:
            return {gp_Dir(0, 0, 1), gp_Dir(1, 0, 0), gp_Vec(0, 0, 1)};
        case OS_GEOMETRY_RIGHT:
            return {gp_Dir(1, 0, 0), gp_Dir(0, 1, 0), gp_Vec(1, 0, 0)};
        default:
            throw std::invalid_argument("未知基准面");
    }
}

gp_Pnt planePoint(int32_t plane, double u, double v) {
    switch (plane) {
        case OS_GEOMETRY_FRONT: return gp_Pnt(u, 0, v);
        case OS_GEOMETRY_TOP: return gp_Pnt(u, v, 0);
        case OS_GEOMETRY_RIGHT: return gp_Pnt(0, u, v);
        default: throw std::invalid_argument("未知基准面");
    }
}

void setError(char *buffer, size_t capacity, const char *message) {
    if (buffer == nullptr || capacity == 0) return;
    std::snprintf(buffer, capacity, "%s", message == nullptr ? "未知几何错误" : message);
}

TopoDS_Face buildProfileFace(int32_t plane, int32_t profile, int32_t polygonSides,
                             double startU, double startV, double endU, double endV) {
    const auto frame = frameFor(plane);
    TopoDS_Face face;

    if (profile == OS_GEOMETRY_RECTANGLE || profile == OS_GEOMETRY_POLYGON) {
        const double left = std::min(startU, endU);
        const double right = std::max(startU, endU);
        const double bottom = std::min(startV, endV);
        const double top = std::max(startV, endV);
        if (right - left <= 1e-8 || top - bottom <= 1e-8) {
            throw std::invalid_argument("闭合轮廓尺寸必须大于零");
        }

        BRepBuilderAPI_MakePolygon polygon;
        if (profile == OS_GEOMETRY_RECTANGLE) {
            polygon.Add(planePoint(plane, left, bottom));
            polygon.Add(planePoint(plane, right, bottom));
            polygon.Add(planePoint(plane, right, top));
            polygon.Add(planePoint(plane, left, top));
        } else {
            if (polygonSides < 3 || polygonSides > 12) throw std::invalid_argument("多边形边数必须在 3 到 12 之间");
            const double centerU = (left + right) * 0.5;
            const double centerV = (bottom + top) * 0.5;
            const double radiusU = (right - left) * 0.5;
            const double radiusV = (top - bottom) * 0.5;
            for (int32_t index = 0; index < polygonSides; ++index) {
                const double angle = -std::acos(-1.0) * 0.5 +
                    static_cast<double>(index) * 2.0 * std::acos(-1.0) / polygonSides;
                polygon.Add(planePoint(plane, centerU + radiusU * std::cos(angle),
                                       centerV + radiusV * std::sin(angle)));
            }
        }
        polygon.Close();
        if (!polygon.IsDone()) throw std::runtime_error("无法建立多边形轮廓");

        BRepBuilderAPI_MakeFace faceBuilder(polygon.Wire());
        if (!faceBuilder.IsDone()) throw std::runtime_error("无法建立多边形平面轮廓");
        face = faceBuilder.Face();
    } else if (profile == OS_GEOMETRY_REGULAR_POLYGON || profile == OS_GEOMETRY_INSCRIBED_POLYGON) {
        if (polygonSides < 3 || polygonSides > 40) throw std::invalid_argument("多边形边数必须在 3 到 40 之间");
        double radius = std::hypot(endU-startU,endV-startV);
        double angle = std::atan2(endV-startV,endU-startU);
        if (radius <= 1e-8) throw std::invalid_argument("多边形定义圆半径必须大于零");
        if (profile == OS_GEOMETRY_INSCRIBED_POLYGON) {
            radius /= std::cos(std::acos(-1.0)/polygonSides);
            angle += std::acos(-1.0)/polygonSides;
        }
        BRepBuilderAPI_MakePolygon polygon;
        for (int32_t index = 0; index < polygonSides; ++index) {
            const double theta = angle+index*2.0*std::acos(-1.0)/polygonSides;
            polygon.Add(planePoint(plane,startU+radius*std::cos(theta),startV+radius*std::sin(theta)));
        }
        polygon.Close();
        if (!polygon.IsDone()) throw std::runtime_error("无法建立正多边形轮廓");
        BRepBuilderAPI_MakeFace builder(polygon.Wire());
        if (!builder.IsDone()) throw std::runtime_error("无法建立正多边形面");
        face = builder.Face();
    } else if (profile == OS_GEOMETRY_CIRCLE) {
        const double radius = std::hypot(endU - startU, endV - startV);
        if (radius <= 1e-8) throw std::invalid_argument("圆形轮廓半径必须大于零");

        const gp_Ax2 axis(planePoint(plane, startU, startV), frame.normal, frame.xDirection);
        const gp_Circ circle(axis, radius);
        BRepBuilderAPI_MakeEdge edgeBuilder(circle);
        if (!edgeBuilder.IsDone()) throw std::runtime_error("无法建立圆形轮廓边");
        BRepBuilderAPI_MakeWire wireBuilder(edgeBuilder.Edge());
        if (!wireBuilder.IsDone()) throw std::runtime_error("无法建立圆形闭合轮廓");
        BRepBuilderAPI_MakeFace faceBuilder(wireBuilder.Wire());
        if (!faceBuilder.IsDone()) throw std::runtime_error("无法建立圆形平面轮廓");
        face = faceBuilder.Face();
    } else {
        throw std::invalid_argument("当前只支持矩形和圆形轮廓");
    }

    return face;
}

TopoDS_Face buildSlotFace(const double *p) {
    const int32_t plane=static_cast<int32_t>(p[20] != 0 ? OS_GEOMETRY_FRONT : p[1]);
    const double ax=p[4],ay=p[5],bx=p[6],by=p[7],radius=p[3]/2;
    const double sweep=p[35];
    if (!std::isfinite(radius) || radius<=1e-8 || !std::isfinite(sweep) || !std::isfinite(p[33]) || !std::isfinite(p[34])) throw std::invalid_argument("槽口宽度或圆弧无效");
    BRepBuilderAPI_MakePolygon polygon;
    auto add=[&](double x,double y) { polygon.Add(planePoint(plane,x,y)); };
    if (std::abs(sweep)<1e-8) {
        const double dx=bx-ax,dy=by-ay,length=std::hypot(dx,dy);
        if (length<=1e-8) throw std::invalid_argument("槽口两端点不能重合");
        const double angle=std::atan2(dy,dx),pi=std::acos(-1.0);
        for (int i=0;i<=64;++i) { const double t=angle-pi/2+pi*i/64; add(bx+radius*std::cos(t),by+radius*std::sin(t)); }
        for (int i=0;i<=64;++i) { const double t=angle+pi/2+pi*i/64; add(ax+radius*std::cos(t),ay+radius*std::sin(t)); }
    } else {
        const double cx=p[33],cy=p[34],pathRadius=std::hypot(ax-cx,ay-cy),pi=std::acos(-1.0);
        if (pathRadius<=radius+1e-8 || std::abs(sweep)>=2*pi) throw std::invalid_argument("圆弧槽口半径或角度无效");
        const double start=std::atan2(ay-cy,ax-cx),end=start+sweep,sign=sweep>0 ? 1 : -1;
        const int count=std::max(32,std::min(256,static_cast<int>(std::ceil(std::abs(sweep)*64))));
        for (int i=0;i<=count;++i) { const double t=start+sweep*i/count; add(cx+(pathRadius+radius)*std::cos(t),cy+(pathRadius+radius)*std::sin(t)); }
        const double endTangent=end+sign*pi/2;
        for (int i=0;i<=32;++i) { const double t=endTangent-sign*pi/2+sign*pi*i/32; add(bx+radius*std::cos(t),by+radius*std::sin(t)); }
        for (int i=0;i<=count;++i) { const double t=start+sweep*(1.0-static_cast<double>(i)/count); add(cx+(pathRadius-radius)*std::cos(t),cy+(pathRadius-radius)*std::sin(t)); }
        const double startTangent=start-sign*pi/2;
        for (int i=0;i<=32;++i) { const double t=startTangent-sign*pi/2+sign*pi*i/32; add(ax+radius*std::cos(t),ay+radius*std::sin(t)); }
    }
    polygon.Close();
    if (!polygon.IsDone()) throw std::runtime_error("槽口轮廓构建失败");
    BRepBuilderAPI_MakeFace face(polygon.Wire());
    if (!face.IsDone()) throw std::runtime_error("槽口面构建失败");
    return face.Face();
}

gp_Dir planeVDirection(int32_t plane) {
    switch (plane) {
        case OS_GEOMETRY_FRONT: return gp_Dir(0, 0, 1);
        case OS_GEOMETRY_TOP: return gp_Dir(0, 1, 0);
        case OS_GEOMETRY_RIGHT: return gp_Dir(0, 0, 1);
        default: throw std::invalid_argument("未知基准面");
    }
}

TopoDS_Shape buildShape(int32_t plane, int32_t profile, int32_t polygonSides, double startU, double startV,
                        double endU, double endV, double depth) {
    const auto frame = frameFor(plane);
    const auto face = buildProfileFace(plane, profile, polygonSides, startU, startV, endU, endV);
    BRepPrimAPI_MakePrism prism(face, frame.extrusion * depth, Standard_True);
    prism.Build();
    if (!prism.IsDone() || prism.Shape().IsNull()) throw std::runtime_error("拉伸运算失败");
    return prism.Shape();
}

TopoDS_Shape buildRevolutionShape(int32_t plane, int32_t profile, int32_t polygonSides, double startU, double startV,
                                  double endU, double endV, int32_t axis, double angle = 2.0 * std::acos(-1.0)) {
    if (axis != OS_GEOMETRY_REVOLUTION_HORIZONTAL && axis != OS_GEOMETRY_REVOLUTION_VERTICAL) {
        throw std::invalid_argument("未知旋转轴");
    }

    const bool verticalAxis = axis == OS_GEOMETRY_REVOLUTION_VERTICAL;
    const double axisCoordinate = 0.0;
    if (profile == OS_GEOMETRY_RECTANGLE || profile == OS_GEOMETRY_POLYGON) {
        const double radialMinimum = verticalAxis ? std::min(startU, endU) : std::min(startV, endV);
        const double radialMaximum = verticalAxis ? std::max(startU, endU) : std::max(startV, endV);
        if (radialMinimum <= axisCoordinate && radialMaximum >= axisCoordinate) {
            throw std::invalid_argument("旋转矩形轮廓必须位于旋转轴的一侧，不能跨越或接触旋转轴");
        }
    } else if (profile == OS_GEOMETRY_REGULAR_POLYGON || profile == OS_GEOMETRY_INSCRIBED_POLYGON) {
        if (polygonSides < 3 || polygonSides > 40) throw std::invalid_argument("多边形边数必须在 3 到 40 之间");
        double radius = std::hypot(endU-startU,endV-startV);
        double angle = std::atan2(endV-startV,endU-startU);
        if (profile == OS_GEOMETRY_INSCRIBED_POLYGON) {
            radius /= std::cos(std::acos(-1.0)/polygonSides);
            angle += std::acos(-1.0)/polygonSides;
        }
        double minimum = 1e100, maximum = -1e100;
        for (int32_t index = 0; index < polygonSides; ++index) {
            const double theta = angle+index*2.0*std::acos(-1.0)/polygonSides;
            const double coordinate = verticalAxis ? startU+radius*std::cos(theta) : startV+radius*std::sin(theta);
            minimum = std::min(minimum,coordinate); maximum = std::max(maximum,coordinate);
        }
        if (minimum <= 1e-8 && maximum >= -1e-8) throw std::invalid_argument("旋转多边形轮廓必须位于旋转轴一侧");
    } else if (profile == OS_GEOMETRY_CIRCLE) {
        const double radius = std::hypot(endU - startU, endV - startV);
        const double centerDistance = std::abs(verticalAxis ? startU : startV);
        if (radius <= 1e-8 || centerDistance <= radius + 1e-8) {
            throw std::invalid_argument("旋转圆形轮廓必须与旋转轴保持间距");
        }
    }

    const auto direction = verticalAxis ? planeVDirection(plane) : frameFor(plane).xDirection;
    const gp_Ax1 revolutionAxis(planePoint(plane, 0, 0), direction);
    const auto face = buildProfileFace(plane, profile, polygonSides, startU, startV, endU, endV);
    BRepPrimAPI_MakeRevol revolution(face, revolutionAxis, angle, Standard_True);
    revolution.Build();
    if (!revolution.IsDone() || revolution.Shape().IsNull()) throw std::runtime_error("旋转凸台运算失败");
    return revolution.Shape();
}

// Independent feature construction; the parameter ABI contains no OCCT types.
gp_Vec parameterDirection(const double *p) {
    if (p[20] != 0) return gp_Vec(p[30],p[31],p[32]);
    return frameFor(static_cast<int32_t>(p[1])).extrusion;
}

gp_Trsf parameterPlacement(const double *p) {
    gp_Trsf transform;
    if (p[20] != 0) {
        gp_Vec u(p[24],p[25],p[26]),v(p[27],p[28],p[29]),n(p[30],p[31],p[32]);
        if (std::abs(u.Magnitude()-1)>1e-6 || std::abs(v.Magnitude()-1)>1e-6 || std::abs(n.Magnitude()-1)>1e-6 ||
            std::abs(u.Dot(v))>1e-6 || std::abs(u.Dot(n))>1e-6 || std::abs(v.Dot(n))>1e-6) throw std::invalid_argument("草图支撑坐标轴无效");
        transform.SetValues(p[24],p[30],p[27],p[21],p[25],p[31],p[28],p[22],p[26],p[32],p[29],p[23]);
    }
    return transform;
}

TopoDS_Shape translated(const TopoDS_Shape &shape, const gp_Vec &offset) {
    gp_Trsf t; t.SetTranslation(offset);
    return BRepBuilderAPI_Transform(shape,t,Standard_True).Shape();
}

TopoDS_Shape parameterShape(const double *p, const TopoDS_Shape *base = nullptr, const double *baseParameters = nullptr) {
    for (size_t i=0;i<33;++i) if (!std::isfinite(p[i])) throw std::invalid_argument("特征参数必须为有限数值");
    const auto plane=static_cast<int32_t>(p[20] != 0 ? OS_GEOMETRY_FRONT : p[1]);
    const auto profile=static_cast<int32_t>(p[2]),sides=static_cast<int32_t>(p[3]);
    const auto direction=parameterDirection(p);
    double offset=p[10];
    if (p[19] != 0 && baseParameters) {
        const double sign=baseParameters[11] != 0 ? -1 : 1;
        offset += sign*(baseParameters[12] != 0 ? baseParameters[8]/2 : baseParameters[8])+baseParameters[10];
    }
    TopoDS_Shape shape;
    if (p[0] == 1) {
        if (p[14]<=0 || p[14]+p[15]>360+1e-8 || p[15]<0) throw std::invalid_argument("旋转角度总和必须大于 0 且不超过 360°");
        const double sign=p[11] != 0 ? -1 : 1;
        const double radians=sign*(p[14]+p[15])*std::acos(-1.0)/180;
        shape=buildRevolutionShape(plane,profile,sides,p[4],p[5],p[6],p[7],static_cast<int32_t>(p[13]),radians);
        if (p[15]>0) {
            const auto axisDirection=p[13] == OS_GEOMETRY_REVOLUTION_VERTICAL ? planeVDirection(plane) : frameFor(plane).xDirection;
            gp_Trsf t; t.SetRotation(gp_Ax1(planePoint(plane,0,0),axisDirection),-sign*p[15]*std::acos(-1.0)/180);
            shape=BRepBuilderAPI_Transform(shape,t,Standard_True).Shape();
        }
    } else if (p[0] == 0) {
        if (p[8]<=0 || p[9]<0 || p[16]<0 || p[17]<0) throw std::invalid_argument("深度／薄壁厚度无效");
        const double sign=p[11] != 0 ? -1 : 1;
        double start=p[12] != 0 ? -p[8]/2 : -p[9];
        double end=p[12] != 0 ? p[8]/2 : p[8];
        auto placement=parameterPlacement(p);
        if (p[18] != 0) {
            if (!base) throw std::invalid_argument("完全贯穿仅适用于切除");
            Bnd_Box bounds; BRepBndLib::Add(*base,bounds);
            double x0,y0,z0,x1,y1,z1; bounds.Get(x0,y0,z0,x1,y1,z1);
            const gp_Pnt origin=p[20] != 0 ? gp_Pnt(p[21],p[22],p[23]) : gp_Pnt(0,0,0);
            double farthest=0;
            for (double x : {x0,x1}) for (double y : {y0,y1}) for (double z : {z0,z1}) {
                const double along=gp_Vec(origin,gp_Pnt(x,y,z)).Dot(direction)*sign-offset*sign;
                farthest=std::max(farthest,along);
            }
            start=-1e-5; end=farthest+1e-5;
            if (end<=0) throw std::invalid_argument("贯穿方向未与实体相交，请反向");
        }
        auto face=profile == OS_GEOMETRY_SLOT ? buildSlotFace(p) : buildProfileFace(plane,profile,sides,p[4],p[5],p[6],p[7]);
        if (p[20] != 0) face=TopoDS::Face(BRepBuilderAPI_Transform(face,placement,Standard_True).Shape());
        face=TopoDS::Face(translated(face,direction*(offset+sign*start)));
        BRepPrimAPI_MakePrism prism(face,direction*(sign*(end-start)),Standard_True);
        prism.Build(); if (!prism.IsDone()) throw std::runtime_error("参数化拉伸失败");
        shape=prism.Shape();
        if (p[16]>0) {
            if (profile == OS_GEOMETRY_SLOT) throw std::invalid_argument("槽口暂不支持薄壁拉伸");
            double inner[33]; std::copy(p,p+33,inner); inner[16]=0;
            const double thickness=p[16];
            if (p[17]>0) {
                if (p[18] != 0 || 2*p[17]>=end-start-1e-8) throw std::invalid_argument("封闭端面厚度超过可用深度或不能用于贯穿薄壁切除");
                inner[8]=end-start-2*p[17]; inner[9]=0; inner[12]=0;
                inner[10]=offset+sign*(start+p[17]); inner[19]=0; inner[17]=0;
            }
            if (profile == OS_GEOMETRY_RECTANGLE) {
                inner[4]=std::min(p[4],p[6])+thickness; inner[6]=std::max(p[4],p[6])-thickness;
                inner[5]=std::min(p[5],p[7])+thickness; inner[7]=std::max(p[5],p[7])-thickness;
                if (inner[6]<=inner[4] || inner[7]<=inner[5]) throw std::invalid_argument("薄壁厚度超过轮廓可用尺寸");
            } else if (profile == OS_GEOMETRY_CIRCLE || profile == OS_GEOMETRY_REGULAR_POLYGON || profile == OS_GEOMETRY_INSCRIBED_POLYGON) {
                const double oldRadius=std::hypot(p[6]-p[4],p[7]-p[5]);
                const double inset=profile == OS_GEOMETRY_REGULAR_POLYGON ? thickness/std::cos(std::acos(-1.0)/sides) : thickness;
                const double radius=oldRadius-inset;
                if (radius<=1e-8) throw std::invalid_argument("薄壁厚度超过轮廓半径");
                inner[6]=p[4]+(p[6]-p[4])*radius/oldRadius; inner[7]=p[5]+(p[7]-p[5])*radius/oldRadius;
            } else throw std::invalid_argument("旧版非正多边形轮廓不支持薄壁，请重建为正多边形");
            const auto inside=parameterShape(inner,base,baseParameters);
            BRepAlgoAPI_Cut hollow(shape,inside); hollow.Build();
            if (!hollow.IsDone()) throw std::runtime_error("薄壁拉伸失败");
            shape=hollow.Shape();
        }
        return shape;
    } else throw std::invalid_argument("未知特征类型");
    if (p[20] != 0) shape=BRepBuilderAPI_Transform(shape,parameterPlacement(p),Standard_True).Shape();
    return translated(shape,direction*offset);
}


void appendEdges(const TopoDS_Shape &shape, double deflection, std::vector<double> &positions, std::vector<uint32_t> *edgeIds=nullptr) {
    TopTools_IndexedMapOfShape edges; TopExp::MapShapes(shape,TopAbs_EDGE,edges);
    for (Standard_Integer edgeIndex=1;edgeIndex<=edges.Extent();++edgeIndex) {
        const auto edge = TopoDS::Edge(edges(edgeIndex));
        BRepAdaptor_Curve curve(edge);
        GCPnts_QuasiUniformDeflection discretizer(curve, deflection);
        if (!discretizer.IsDone() || discretizer.NbPoints() < 2) continue;
        for (Standard_Integer index = 1; index < discretizer.NbPoints(); ++index) {
            const auto first = curve.Value(discretizer.Parameter(index));
            const auto second = curve.Value(discretizer.Parameter(index + 1));
            positions.insert(positions.end(), {first.X(), first.Y(), first.Z(), second.X(), second.Y(), second.Z()});
            if (edgeIds) edgeIds->push_back(edgeIndex);
        }
    }
}

void appendTriangles(const TopoDS_Shape &shape, std::vector<double> &positions,
                     std::vector<double> &normals, std::vector<uint32_t> &indices, std::vector<uint32_t> *faceIds=nullptr) {
    uint32_t faceId=0;
    for (TopExp_Explorer explorer(shape, TopAbs_FACE); explorer.More(); explorer.Next(),++faceId) {
        const auto face = TopoDS::Face(explorer.Current());
        TopLoc_Location location;
        const auto triangulation = BRep_Tool::Triangulation(face, location);
        if (triangulation.IsNull()) continue;

        BRepAdaptor_Surface surface(face);
        for (Standard_Integer index = 1; index <= triangulation->NbTriangles(); ++index) {
            Standard_Integer first, second, third;
            triangulation->Triangle(index).Get(first, second, third);
            if (face.Orientation() == TopAbs_REVERSED) std::swap(second, third);

            gp_Pnt points[3] = {
                triangulation->Node(first).Transformed(location.Transformation()),
                triangulation->Node(second).Transformed(location.Transformation()),
                triangulation->Node(third).Transformed(location.Transformation())
            };
            gp_Vec normal(points[0], points[1]);
            normal = normal.Crossed(gp_Vec(points[0], points[2]));
            if (normal.SquareMagnitude() <= 1e-24) continue;
            normal.Normalize();
            if (faceIds) faceIds->push_back(faceId);

            const Standard_Integer nodes[3]={first,second,third};
            for (int corner=0;corner<3;++corner) {
                const auto &point=points[corner];
                gp_Vec vertexNormal=normal;
                if (triangulation->HasUVNodes()) {
                    const auto uv=triangulation->UVNode(nodes[corner]);
                    gp_Pnt evaluated; gp_Vec du,dv;
                    surface.D1(uv.X(),uv.Y(),evaluated,du,dv);
                    auto candidate=du.Crossed(dv);
                    if (candidate.SquareMagnitude()>1e-24) {
                        candidate.Normalize();
                        if (face.Orientation()==TopAbs_REVERSED) candidate.Reverse();
                        vertexNormal=candidate;
                    }
                }
                positions.insert(positions.end(), {point.X(), point.Y(), point.Z()});
                normals.insert(normals.end(), {vertexNormal.X(), vertexNormal.Y(), vertexNormal.Z()});
                indices.push_back(static_cast<uint32_t>(indices.size()));
            }
        }
    }
}

template <typename T>
T *copyBuffer(const std::vector<T> &source) {
    if (source.empty()) return nullptr;
    auto *destination = static_cast<T *>(std::malloc(source.size() * sizeof(T)));
    if (destination == nullptr) throw std::bad_alloc();
    std::memcpy(destination, source.data(), source.size() * sizeof(T));
    return destination;
}

} // namespace

extern "C" int32_t os_geometry_build_features(const double *baseParameters,size_t baseCount,
    const double *modifier,size_t modifierCount,int32_t modifierKind,double deflection,
    OSGeometryMesh *output,char *error,size_t capacity) {
    if (!output) { setError(error,capacity,"网格输出为空"); return 1; }
    *output={};
    try {
        if (!baseParameters || (baseCount != 33 && baseCount != 36) || !std::isfinite(deflection) || deflection<=0) throw std::invalid_argument("特征参数或精度无效");
        if ((baseParameters[2] == OS_GEOMETRY_SLOT) != (baseCount == 36)) throw std::invalid_argument("槽口参数长度无效");
        if (baseCount == 36) for (size_t i=33;i<36;++i) if (!std::isfinite(baseParameters[i])) throw std::invalid_argument("槽口参数必须为有限数值");
        const auto base=parameterShape(baseParameters);
        auto shape=base;
        auto applyCut=[&](const TopoDS_Shape &cutter) {
            GProp_GProps before; BRepGProp::VolumeProperties(shape,before);
            BRepAlgoAPI_Cut cut(shape,cutter); cut.Build();
            if (!cut.IsDone() || cut.Shape().IsNull()) throw std::runtime_error("特征切除失败");
            GProp_GProps after; BRepGProp::VolumeProperties(cut.Shape(),after);
            if (std::abs(after.Mass())<=1e-9 || std::abs(after.Mass())>=std::abs(before.Mass())-1e-9) throw std::invalid_argument("切除必须与实体相交且不能移除整个实体");
            shape=cut.Shape();
        };
        std::function<void(const double*,size_t,int32_t)> applyModifier;
        applyModifier=[&](const double *modifier,size_t modifierCount,int32_t modifierKind) {
        if (modifierKind == 4) {
            if (!modifier) throw std::invalid_argument("特征历史为空");
            size_t cursor=0;
            while (cursor<modifierCount) {
                if (modifierCount-cursor<2) throw std::invalid_argument("特征历史格式无效");
                const auto kind=static_cast<int32_t>(modifier[cursor]);
                const double countValue=modifier[cursor+1];
                if (!std::isfinite(countValue) || countValue<0 || countValue>modifierCount-cursor-2 || countValue != std::floor(countValue) || kind<1 || kind>5 || kind==4) throw std::invalid_argument("特征历史记录无效");
                const auto count=static_cast<size_t>(countValue);
                applyModifier(modifier+cursor+2,count,kind); cursor+=count+2;
            }
        } else if (modifierKind == 5) {
            if (!modifier || (modifierCount != 33 && modifierCount != 36) || ((modifier[2] == OS_GEOMETRY_SLOT) != (modifierCount == 36))) throw std::invalid_argument("追加凸台参数无效");
            BRepAlgoAPI_Fuse fuse(shape,parameterShape(modifier)); fuse.Build();
            if (!fuse.IsDone() || fuse.Shape().IsNull()) throw std::runtime_error("凸台合并失败");
            shape=fuse.Shape();
        } else if (modifierKind == 1) {
            if (!modifier || (modifierCount != 33 && modifierCount != 36) || ((modifier[2] == OS_GEOMETRY_SLOT) != (modifierCount == 36))) throw std::invalid_argument("切除参数无效");
            applyCut(parameterShape(modifier,&shape,baseParameters));
        } else if (modifierKind == 2) {
            if (!modifier || (modifierCount != 3 && modifierCount != 8) || !std::isfinite(modifier[2]) || modifier[2]<=0 || modifier[1]<2 || modifier[1]>50 || modifier[0]<0 || modifier[0]>2) throw std::invalid_argument("阵列参数无效");
            const int secondCount=modifierCount == 8 ? static_cast<int>(modifier[5]) : 1;
            if (modifierCount == 8 && (secondCount<1 || secondCount>50 || modifier[1]*secondCount>250 || !std::isfinite(modifier[6]) || modifier[6]<=0 || modifier[4]<0 || modifier[4]>2 || (secondCount>1 && modifier[0] == modifier[4]))) throw std::invalid_argument("第二方向阵列参数无效");
            BRep_Builder builder; TopoDS_Compound compound; builder.MakeCompound(compound);
            for (int j=0;j<secondCount;++j) for (int i=0;i<static_cast<int>(modifier[1]);++i) {
                const double primary=i*modifier[2]*(modifierCount == 8 ? modifier[3] : 1);
                const double secondary=modifierCount == 8 ? j*modifier[6]*modifier[7] : 0;
                gp_Vec step(modifier[0] == 0 ? primary : 0,modifier[0] == 1 ? primary : 0,modifier[0] == 2 ? primary : 0);
                if (modifierCount == 8) step += gp_Vec(modifier[4] == 0 ? secondary : 0,modifier[4] == 1 ? secondary : 0,modifier[4] == 2 ? secondary : 0);
                builder.Add(compound,translated(base,step));
            }
            shape=compound;
        } else if (modifierKind == 3) {
            if (!modifier || modifierCount == 0 || modifierCount%37 != 0) throw std::invalid_argument("孔位置参数无效");
            for (size_t index=0;index<modifierCount;index+=37) {
                const double *p=modifier+index;
                applyCut(parameterShape(p,&base,baseParameters));
                if (p[33] == 1) {
                    if (!std::isfinite(p[34]) || p[34]<=2*std::hypot(p[6]-p[4],p[7]-p[5]) || !std::isfinite(p[35]) || p[35]<=0) throw std::invalid_argument("沉头孔尺寸无效");
                    double head[33]; std::copy(p,p+33,head); head[6]=head[4]+p[34]/2; head[7]=head[5]; head[8]=p[35]; head[18]=0;
                    applyCut(parameterShape(head,&base,baseParameters));
                } else if (p[33] == 2) {
                    const double small=std::hypot(p[6]-p[4],p[7]-p[5]),large=p[34]/2;
                    if (!std::isfinite(large) || large<=small || !std::isfinite(p[36]) || p[36]<=0 || p[36]>=180) throw std::invalid_argument("锥形沉头尺寸无效");
                    const double height=(large-small)/std::tan(p[36]*std::acos(-1.0)/360);
                    gp_Pnt center=planePoint(p[20] != 0 ? OS_GEOMETRY_FRONT : static_cast<int32_t>(p[1]),p[4],p[5]);
                    if (p[20] != 0) center.Transform(parameterPlacement(p));
                    const auto direction=parameterDirection(p)*(p[11] != 0 ? -1 : 1);
                    center.Translate(parameterDirection(p)*p[10]);
                    const auto cone=BRepPrimAPI_MakeCone(gp_Ax2(center,gp_Dir(direction)),large,small,height).Shape();
                    applyCut(cone);
                } else if (p[33] != 0) throw std::invalid_argument("未知孔类型");
            }
        } else if (modifierKind != 0) throw std::invalid_argument("未知修改特征");
        };
        applyModifier(modifier,modifierCount,modifierKind);
        if (!BRepCheck_Analyzer(shape,Standard_True).IsValid()) throw std::runtime_error("特征结果未通过拓扑有效性检查");
        GProp_GProps properties; BRepGProp::VolumeProperties(shape,properties);
        const double volume=std::abs(properties.Mass());
        if (!std::isfinite(volume) || volume<=0) throw std::runtime_error("特征体积无效");
        BRepMesh_IncrementalMesh mesher(shape,deflection,Standard_False,0.25,Standard_True);
        if (!mesher.IsDone()) throw std::runtime_error("特征网格化失败");
        std::vector<double> positions,normals,edges; std::vector<uint32_t> indices;
        std::vector<uint32_t> faceIds;
        appendTriangles(shape,positions,normals,indices,&faceIds);
        std::vector<uint32_t> edgeIds; appendEdges(shape,deflection,edges,&edgeIds);
        output->edge_ids=copyBuffer(edgeIds);
        TopTools_IndexedMapOfShape vertices; TopExp::MapShapes(shape,TopAbs_VERTEX,vertices);
        std::vector<double> vertexPositions;
        for (Standard_Integer i=1;i<=vertices.Extent();++i) {
            const auto point=BRep_Tool::Pnt(TopoDS::Vertex(vertices(i)));
            vertexPositions.insert(vertexPositions.end(),{point.X(),point.Y(),point.Z()});
        }
        output->vertex_positions=copyBuffer(vertexPositions); output->topology_vertex_count=vertices.Extent();
        output->triangle_face_ids=copyBuffer(faceIds);
        output->positions=copyBuffer(positions); output->normals=copyBuffer(normals); output->indices=copyBuffer(indices); output->edge_positions=copyBuffer(edges);
        output->vertex_count=positions.size()/3; output->index_count=indices.size(); output->edge_vertex_count=edges.size()/3; output->volume=volume;
        return 0;
    } catch (const Standard_Failure &failure) { setError(error,capacity,failure.GetMessageString()); }
      catch (const std::exception &failure) { setError(error,capacity,failure.what()); }
      catch (...) { setError(error,capacity,"参数化特征未知错误"); }
    os_geometry_mesh_free(output); return 1;
}

extern "C" int32_t os_geometry_build_extrusion(
    int32_t plane, int32_t profile, int32_t polygon_sides, double start_u, double start_v, double end_u, double end_v,
    double depth, double linear_deflection, OSGeometryMesh *output,
    char *error_message, size_t error_capacity) {
    if (output == nullptr) {
        setError(error_message, error_capacity, "网格输出参数为空");
        return 1;
    }
    *output = {};

    try {
        if (!std::isfinite(depth) || depth <= 0) throw std::invalid_argument("拉伸深度必须是有限正数");
        if (!std::isfinite(linear_deflection) || linear_deflection <= 0) throw std::invalid_argument("网格精度参数无效");
        const auto shape = buildShape(plane, profile, polygon_sides, start_u, start_v, end_u, end_v, depth);
        if (!BRepCheck_Analyzer(shape, Standard_True).IsValid()) throw std::runtime_error("OCCT 返回的实体未通过拓扑有效性检查");

        GProp_GProps properties;
        BRepGProp::VolumeProperties(shape, properties);
        const double volume = std::abs(properties.Mass());
        if (!std::isfinite(volume) || volume <= 0) throw std::runtime_error("拉伸结果体积无效");

        BRepMesh_IncrementalMesh mesher(shape, linear_deflection, Standard_False, 0.25, Standard_True);
        if (!mesher.IsDone()) throw std::runtime_error("实体三角网格化失败");

        std::vector<double> positions;
        std::vector<double> normals;
        std::vector<uint32_t> indices;
        std::vector<double> edgePositions;
        appendTriangles(shape, positions, normals, indices);
        appendEdges(shape, linear_deflection, edgePositions);
        if (indices.empty()) throw std::runtime_error("实体没有可显示的三角网格");

        output->positions = copyBuffer(positions);
        output->normals = copyBuffer(normals);
        output->indices = copyBuffer(indices);
        output->edge_positions = copyBuffer(edgePositions);
        output->vertex_count = positions.size() / 3;
        output->index_count = indices.size();
        output->edge_vertex_count = edgePositions.size() / 3;
        output->volume = volume;
        return 0;
    } catch (const Standard_Failure &failure) {
        os_geometry_mesh_free(output);
        setError(error_message, error_capacity, failure.GetMessageString());
    } catch (const std::exception &failure) {
        os_geometry_mesh_free(output);
        setError(error_message, error_capacity, failure.what());
    } catch (...) {
        os_geometry_mesh_free(output);
        setError(error_message, error_capacity, "OCCT 几何运算发生未知错误");
    }
    return 1;
}

extern "C" int32_t os_geometry_build_revolution(
    int32_t plane, int32_t profile, int32_t polygon_sides, double start_u, double start_v, double end_u, double end_v,
    int32_t axis, double linear_deflection, OSGeometryMesh *output,
    char *error_message, size_t error_capacity) {
    if (output == nullptr) {
        setError(error_message, error_capacity, "网格输出参数为空");
        return 1;
    }
    *output = {};

    try {
        if (!std::isfinite(linear_deflection) || linear_deflection <= 0) {
            throw std::invalid_argument("网格精度参数无效");
        }
        const auto shape = buildRevolutionShape(plane, profile, polygon_sides, start_u, start_v, end_u, end_v, axis);
        if (!BRepCheck_Analyzer(shape, Standard_True).IsValid()) {
            throw std::runtime_error("OCCT 返回的旋转实体未通过拓扑有效性检查");
        }

        GProp_GProps properties;
        BRepGProp::VolumeProperties(shape, properties);
        const double volume = std::abs(properties.Mass());
        if (!std::isfinite(volume) || volume <= 0) throw std::runtime_error("旋转结果体积无效");

        BRepMesh_IncrementalMesh mesher(shape, linear_deflection, Standard_False, 0.25, Standard_True);
        if (!mesher.IsDone()) throw std::runtime_error("旋转实体三角网格化失败");

        std::vector<double> positions;
        std::vector<double> normals;
        std::vector<uint32_t> indices;
        std::vector<double> edgePositions;
        appendTriangles(shape, positions, normals, indices);
        appendEdges(shape, linear_deflection, edgePositions);
        if (indices.empty()) throw std::runtime_error("旋转结果没有可显示的三角网格");

        output->positions = copyBuffer(positions);
        output->normals = copyBuffer(normals);
        output->indices = copyBuffer(indices);
        output->edge_positions = copyBuffer(edgePositions);
        output->vertex_count = positions.size() / 3;
        output->index_count = indices.size();
        output->edge_vertex_count = edgePositions.size() / 3;
        output->volume = volume;
        return 0;
    } catch (const Standard_Failure &failure) {
        os_geometry_mesh_free(output);
        setError(error_message, error_capacity, failure.GetMessageString());
    } catch (const std::exception &failure) {
        os_geometry_mesh_free(output);
        setError(error_message, error_capacity, failure.what());
    } catch (...) {
        os_geometry_mesh_free(output);
        setError(error_message, error_capacity, "OCCT 旋转运算发生未知错误");
    }
    return 1;
}

extern "C" int32_t os_geometry_build_cut_extrusion(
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
    size_t error_capacity) {
    if (output == nullptr) {
        setError(error_message, error_capacity, "网格输出参数为空");
        return 1;
    }
    *output = {};

    try {
        if (!std::isfinite(base_depth) || base_depth <= 0) throw std::invalid_argument("基体拉伸深度必须是有限正数");
        if (!std::isfinite(cut_depth) || cut_depth <= 0) throw std::invalid_argument("切除深度必须是有限正数");
        if (!std::isfinite(linear_deflection) || linear_deflection <= 0) throw std::invalid_argument("网格精度参数无效");

        const auto frame = frameFor(plane);
        const auto base = buildShape(plane, base_profile, base_polygon_sides, base_start_u, base_start_v, base_end_u, base_end_v, base_depth);
        const auto cutterAtSketchPlane = buildShape(plane, cut_profile, cut_polygon_sides, cut_start_u, cut_start_v,
                                                    cut_end_u, cut_end_v, cut_depth);
        gp_Trsf placement;
        placement.SetTranslation(frame.extrusion * (base_depth - cut_depth));
        const auto cutter = BRepBuilderAPI_Transform(cutterAtSketchPlane, placement, Standard_True).Shape();

        BRepAlgoAPI_Cut booleanCut(base, cutter);
        booleanCut.Build();
        if (!booleanCut.IsDone() || booleanCut.Shape().IsNull()) throw std::runtime_error("OCCT 拉伸切除运算失败");
        const auto shape = booleanCut.Shape();
        if (!BRepCheck_Analyzer(shape, Standard_True).IsValid()) throw std::runtime_error("OCCT 返回的切除结果未通过拓扑有效性检查");

        GProp_GProps baseProperties;
        GProp_GProps resultProperties;
        BRepGProp::VolumeProperties(base, baseProperties);
        BRepGProp::VolumeProperties(shape, resultProperties);
        const double baseVolume = std::abs(baseProperties.Mass());
        const double volume = std::abs(resultProperties.Mass());
        if (!std::isfinite(volume) || volume <= 0 || volume >= baseVolume - 1e-9) {
            throw std::invalid_argument("切除轮廓必须与实体相交，且不得移除整个实体");
        }

        BRepMesh_IncrementalMesh mesher(shape, linear_deflection, Standard_False, 0.25, Standard_True);
        if (!mesher.IsDone()) throw std::runtime_error("切除结果三角网格化失败");

        std::vector<double> positions;
        std::vector<double> normals;
        std::vector<uint32_t> indices;
        std::vector<double> edgePositions;
        appendTriangles(shape, positions, normals, indices);
        appendEdges(shape, linear_deflection, edgePositions);
        if (indices.empty()) throw std::runtime_error("切除结果没有可显示的三角网格");

        output->positions = copyBuffer(positions);
        output->normals = copyBuffer(normals);
        output->indices = copyBuffer(indices);
        output->edge_positions = copyBuffer(edgePositions);
        output->vertex_count = positions.size() / 3;
        output->index_count = indices.size();
        output->edge_vertex_count = edgePositions.size() / 3;
        output->volume = volume;
        return 0;
    } catch (const Standard_Failure &failure) {
        os_geometry_mesh_free(output);
        setError(error_message, error_capacity, failure.GetMessageString());
    } catch (const std::exception &failure) {
        os_geometry_mesh_free(output);
        setError(error_message, error_capacity, failure.what());
    } catch (...) {
        os_geometry_mesh_free(output);
        setError(error_message, error_capacity, "OCCT 拉伸切除发生未知错误");
    }
    return 1;
}

extern "C" int32_t os_geometry_build_revolved_cut(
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
    size_t error_capacity) {
    if (output == nullptr) {
        setError(error_message, error_capacity, "网格输出参数为空");
        return 1;
    }
    *output = {};

    try {
        if (!std::isfinite(base_depth) || base_depth <= 0) throw std::invalid_argument("基体拉伸深度必须是有限正数");
        if (!std::isfinite(linear_deflection) || linear_deflection <= 0) throw std::invalid_argument("网格精度参数无效");
        const auto base = buildShape(plane, base_profile, base_polygon_sides,
                                     base_start_u, base_start_v, base_end_u, base_end_v, base_depth);
        const auto cutter = buildRevolutionShape(plane, cut_profile, cut_polygon_sides,
                                                 cut_start_u, cut_start_v, cut_end_u, cut_end_v, axis);
        BRepAlgoAPI_Cut booleanCut(base, cutter);
        booleanCut.Build();
        if (!booleanCut.IsDone() || booleanCut.Shape().IsNull()) throw std::runtime_error("OCCT 旋转切除运算失败");
        const auto shape = booleanCut.Shape();
        if (!BRepCheck_Analyzer(shape, Standard_True).IsValid()) throw std::runtime_error("OCCT 返回的旋转切除结果未通过拓扑有效性检查");

        GProp_GProps baseProperties;
        GProp_GProps resultProperties;
        BRepGProp::VolumeProperties(base, baseProperties);
        BRepGProp::VolumeProperties(shape, resultProperties);
        const double baseVolume = std::abs(baseProperties.Mass());
        const double volume = std::abs(resultProperties.Mass());
        if (!std::isfinite(volume) || volume <= 0 || volume >= baseVolume - 1e-9) {
            throw std::invalid_argument("旋转切除轮廓必须与实体相交，且不得移除整个实体");
        }

        BRepMesh_IncrementalMesh mesher(shape, linear_deflection, Standard_False, 0.25, Standard_True);
        if (!mesher.IsDone()) throw std::runtime_error("旋转切除结果三角网格化失败");
        std::vector<double> positions;
        std::vector<double> normals;
        std::vector<uint32_t> indices;
        std::vector<double> edgePositions;
        appendTriangles(shape, positions, normals, indices);
        appendEdges(shape, linear_deflection, edgePositions);
        if (indices.empty()) throw std::runtime_error("旋转切除结果没有可显示的三角网格");

        output->positions = copyBuffer(positions);
        output->normals = copyBuffer(normals);
        output->indices = copyBuffer(indices);
        output->edge_positions = copyBuffer(edgePositions);
        output->vertex_count = positions.size() / 3;
        output->index_count = indices.size();
        output->edge_vertex_count = edgePositions.size() / 3;
        output->volume = volume;
        return 0;
    } catch (const Standard_Failure &failure) {
        os_geometry_mesh_free(output);
        setError(error_message, error_capacity, failure.GetMessageString());
    } catch (const std::exception &failure) {
        os_geometry_mesh_free(output);
        setError(error_message, error_capacity, failure.what());
    } catch (...) {
        os_geometry_mesh_free(output);
        setError(error_message, error_capacity, "OCCT 旋转切除发生未知错误");
    }
    return 1;
}

extern "C" int32_t os_geometry_build_linear_pattern(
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
    size_t error_capacity) {
    if (output == nullptr) {
        setError(error_message, error_capacity, "网格输出参数为空");
        return 1;
    }
    *output = {};

    try {
        if (!std::isfinite(depth) || depth <= 0) throw std::invalid_argument("基体拉伸深度必须是有限正数");
        if (axis < OS_GEOMETRY_AXIS_X || axis > OS_GEOMETRY_AXIS_Z) throw std::invalid_argument("未知线性阵列方向");
        if (instance_count < 2 || instance_count > 50) throw std::invalid_argument("阵列数量必须在 2 到 50 之间");
        if (!std::isfinite(spacing) || spacing <= 0) throw std::invalid_argument("阵列间距必须是有限正数");
        if (!std::isfinite(linear_deflection) || linear_deflection <= 0) throw std::invalid_argument("网格精度参数无效");

        const auto base = buildShape(plane, profile, polygon_sides, start_u, start_v, end_u, end_v, depth);
        BRep_Builder compoundBuilder;
        TopoDS_Compound compound;
        compoundBuilder.MakeCompound(compound);
        for (int32_t index = 0; index < instance_count; ++index) {
            gp_Vec translation(0, 0, 0);
            translation.SetCoord(axis == OS_GEOMETRY_AXIS_X ? spacing * index : 0,
                                 axis == OS_GEOMETRY_AXIS_Y ? spacing * index : 0,
                                 axis == OS_GEOMETRY_AXIS_Z ? spacing * index : 0);
            gp_Trsf placement;
            placement.SetTranslation(translation);
            const auto instance = BRepBuilderAPI_Transform(base, placement, Standard_True).Shape();
            compoundBuilder.Add(compound, instance);
        }

        if (!BRepCheck_Analyzer(compound, Standard_True).IsValid()) throw std::runtime_error("OCCT 返回的线性阵列未通过拓扑有效性检查");
        GProp_GProps properties;
        BRepGProp::VolumeProperties(compound, properties);
        const double volume = std::abs(properties.Mass());
        if (!std::isfinite(volume) || volume <= 0) throw std::runtime_error("线性阵列结果体积无效");

        BRepMesh_IncrementalMesh mesher(compound, linear_deflection, Standard_False, 0.25, Standard_True);
        if (!mesher.IsDone()) throw std::runtime_error("线性阵列三角网格化失败");
        std::vector<double> positions;
        std::vector<double> normals;
        std::vector<uint32_t> indices;
        std::vector<double> edgePositions;
        appendTriangles(compound, positions, normals, indices);
        appendEdges(compound, linear_deflection, edgePositions);
        if (indices.empty()) throw std::runtime_error("线性阵列结果没有可显示的三角网格");

        output->positions = copyBuffer(positions);
        output->normals = copyBuffer(normals);
        output->indices = copyBuffer(indices);
        output->edge_positions = copyBuffer(edgePositions);
        output->vertex_count = positions.size() / 3;
        output->index_count = indices.size();
        output->edge_vertex_count = edgePositions.size() / 3;
        output->volume = volume;
        return 0;
    } catch (const Standard_Failure &failure) {
        os_geometry_mesh_free(output);
        setError(error_message, error_capacity, failure.GetMessageString());
    } catch (const std::exception &failure) {
        os_geometry_mesh_free(output);
        setError(error_message, error_capacity, failure.what());
    } catch (...) {
        os_geometry_mesh_free(output);
        setError(error_message, error_capacity, "OCCT 线性阵列发生未知错误");
    }
    return 1;
}

extern "C" void os_geometry_mesh_free(OSGeometryMesh *mesh) {
    if (mesh == nullptr) return;
    std::free(mesh->positions);
    std::free(mesh->normals);
    std::free(mesh->indices);
    std::free(mesh->edge_positions);
    std::free(mesh->triangle_face_ids);
    std::free(mesh->vertex_positions);
    std::free(mesh->edge_ids);
    *mesh = {};
}

extern "C" const char *os_geometry_version(void) {
    return "OCCT 7.9.3";
}

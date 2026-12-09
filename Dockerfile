FROM baredevcontainer/zig:0.17.1-trixie AS build

WORKDIR /src

COPY . .

RUN zig build -Doptimize=ReleaseSmall

FROM scratch

WORKDIR /app

COPY --from=build /src/zig-out/bin/wsz /wsz

ENTRYPOINT ["/wsz"]
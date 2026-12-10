{
  description = "Goluwa3 - Vulkan 3D engine with LuaJIT and FFI";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils }:
    flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = nixpkgs.legacyPackages.${system};
        luajit = pkgs.stdenv.mkDerivation {
          name = "luajit";
          src = pkgs.fetchgit {
            url = "https://github.com/LuaJIT/LuaJIT.git";
            rev = "c6ffc141a8762b41703f9287d63d93622a13dd8f";
            sha256 = "sha256-TdmoeU4HbdZ9N36VnEwf+E4hDaRMf8T6YGthDb55zRk=";
          };

          buildInputs = [pkgs.makeWrapper];

          makeFlags = ["PREFIX=$(out)" "XCFLAGS=-DLUAJIT_ENABLE_LUA52COMPAT" "BUILDMODE=static"];

          buildPhase = ''
            make amalg PREFIX=$out XCFLAGS="-DLUAJIT_ENABLE_LUA52COMPAT" BUILDMODE=static
          '';

          installPhase = ''
            make install PREFIX=$out
            ln -sf $out/bin/luajit-2.1.ROLLING $out/bin/luajit
          '';
        };
        
        openresty-gdb-utils = pkgs.fetchgit {
          url = "https://github.com/Revolyssup/openresty-gdb-utils.git";
          rev = "c87bcc56aef37bc823f352b20c8b57ddd979c4e9";
          sha256 = "sha256-vJEmxquj15Im9q2fjt8qNiuanxh/j8+oqNuZnoQA9I8=";
        };
        
        luajit-debug = pkgs.stdenv.mkDerivation {
          name = "luajit-debug";
          src = pkgs.fetchgit {
            url = "https://github.com/LuaJIT/LuaJIT.git";
            rev = "c6ffc141a8762b41703f9287d63d93622a13dd8f";
            sha256 = "sha256-TdmoeU4HbdZ9N36VnEwf+E4hDaRMf8T6YGthDb55zRk=";
          };

          dontStrip = true;

          buildInputs = [pkgs.makeWrapper];

          buildPhase = ''
            make amalg PREFIX=$out \
              XCFLAGS="-DLUAJIT_ENABLE_LUA52COMPAT" \
              CCDEBUG="-g3" \
              BUILDMODE=static
          '';

          installPhase = ''
            make install PREFIX=$out
            mv $out/bin/luajit-2.1.ROLLING $out/bin/luajit_debug
            rm -f $out/bin/luajit
          '';
        };

        luajit-debug-assert = pkgs.stdenv.mkDerivation {
          name = "luajit-debug-assert";
          src = pkgs.fetchgit {
            url = "https://github.com/LuaJIT/LuaJIT.git";
            rev = "c6ffc141a8762b41703f9287d63d93622a13dd8f";
            sha256 = "sha256-TdmoeU4HbdZ9N36VnEwf+E4hDaRMf8T6YGthDb55zRk=";
          };

          dontStrip = true;

          buildInputs = [pkgs.makeWrapper];

          buildPhase = ''
            make amalg PREFIX=$out \
              XCFLAGS="-DLUAJIT_ENABLE_LUA52COMPAT -DLUAJIT_ENABLE_TABLE_BUMP -DLUA_USE_ASSERT -DLUA_USE_APICHECK" \
              CCDEBUG="-g -O0" \
              BUILDMODE=static
          '';

          installPhase = ''
            make install PREFIX=$out
            mv $out/bin/luajit-2.1.ROLLING $out/bin/luajit_assert_debug
            rm -f $out/bin/luajit
          '';
        };

        ciShell = pkgs.mkShell {
          name = "goluwa3-ci";

          buildInputs = with pkgs; [
            # Lua runtime
            luajit
            luajit-debug
            luajit-debug-assert

            # Vulkan development
            vulkan-headers
            vulkan-loader
            vulkan-validation-layers
            vulkan-tools        # vulkaninfo
            shader-slang        # slangc, and the slang libraries the engine compiles shaders with
            mesa                # lavapipe CPU-based Vulkan implementation

            # Wayland development
            wayland
            wayland-protocols
            wayland-scanner
            libxkbcommon

            # TLS/SSL support
            openssl

            # Development and debugging tools
            gdb                 # GNU debugger
          ];

          # Force lavapipe by putting mesa drivers first and setting VK_ICD_FILENAMES
          LD_LIBRARY_PATH = with pkgs; "${mesa}/lib:${vulkan-loader}/lib:${vulkan-validation-layers}/lib:${shader-slang}/lib:${wayland}/lib:${libxkbcommon}/lib:${openssl.out}/lib";
          VULKAN_SDK = "${pkgs.vulkan-headers}";
          VK_LAYER_PATH = "${pkgs.vulkan-validation-layers}/share/vulkan/explicit_layer.d";

          # Force lavapipe software renderer
          VK_ICD_FILENAMES = "${pkgs.mesa}/share/vulkan/icd.d/lvp_icd.x86_64.json";
          LIBGL_ALWAYS_SOFTWARE = "1";

          # Wayland environment
          XDG_RUNTIME_DIR = "/run/user/1000";
          WAYLAND_DISPLAY = "wayland-0";

          shellHook = ''
            export OPENRESTY_GDB="${openresty-gdb-utils}"
            echo "Running with lavapipe software Vulkan renderer"
            echo "VK_ICD_FILENAMES=$VK_ICD_FILENAMES"

            run_tests() {
              ./glw test
            }

            ljgdb() {
              PYTHONWARNINGS="ignore::SyntaxWarning" \
              PYTHONPATH="${openresty-gdb-utils}:$PYTHONPATH" gdb -q \
                -ex "source ${openresty-gdb-utils}/luajit21.py" \
                --args luajit_debug "$@"
            }

            ljgdb_assert() {
              PYTHONWARNINGS="ignore::SyntaxWarning" \
              PYTHONPATH="${openresty-gdb-utils}:$PYTHONPATH" gdb -q \
                -ex "source ${openresty-gdb-utils}/luajit21.py" \
                --args luajit_assert_debug "$@"
            }
          '';
        };
      in
      {
        devShells.default = pkgs.mkShell {
          name = "goluwa3-dev";
          
          buildInputs = with pkgs; [
            # Lua runtime
            luajit
            luajit-debug
            luajit-debug-assert
            
            # Vulkan development
            vulkan-headers
            vulkan-loader
            vulkan-validation-layers
            vulkan-tools        # vulkaninfo
            shader-slang        # slangc, and the slang libraries the engine compiles shaders with
            vulkan-tools-lunarg # vkconfig
            mesa                # lavapipe CPU-based Vulkan implementation
            
            # Wayland development
            wayland
            wayland-protocols
            wayland-scanner
            libxkbcommon
            
            # TLS/SSL support
            openssl
            
            # Development and debugging tools
            renderdoc           # Graphics debugger
            tracy               # Graphics profiler
            gdb                 # GNU debugger
          ];

          LD_LIBRARY_PATH = with pkgs; "${vulkan-loader}/lib:${vulkan-validation-layers}/lib:${shader-slang}/lib:${wayland}/lib:${libxkbcommon}/lib:${renderdoc}/lib:${openssl.out}/lib:${mesa}/lib";
          VULKAN_SDK = "${pkgs.vulkan-headers}";
          VK_LAYER_PATH = "${pkgs.vulkan-validation-layers}/share/vulkan/explicit_layer.d";
          RENDERDOC_LIB = "${pkgs.renderdoc}/lib/librenderdoc.so";
          
          # Wayland environment
          XDG_RUNTIME_DIR = "/run/user/1000";
          WAYLAND_DISPLAY = "wayland-0";
          
          # Prepend RenderDoc bin to PATH so LaunchReplayUI can find qrenderdoc
          shellHook = ''
            export PATH="${pkgs.renderdoc}/bin:$PATH"
            export OPENRESTY_GDB="${openresty-gdb-utils}"
            
            ljgdb() {
              PYTHONWARNINGS="ignore::SyntaxWarning" \
              PYTHONPATH="${openresty-gdb-utils}:$PYTHONPATH" gdb -q \
                -ex "source ${openresty-gdb-utils}/luajit21.py" \
                --args luajit_debug "$@"
            }

            ljgdb_assert() {
              PYTHONWARNINGS="ignore::SyntaxWarning" \
              PYTHONPATH="${openresty-gdb-utils}:$PYTHONPATH" gdb -q \
                -ex "source ${openresty-gdb-utils}/luajit21.py" \
                --args luajit_assert_debug "$@"
            }
          '';
        };

        # CI shell uses lavapipe (software Vulkan) for reproducible headless runs
        devShells.ci = ciShell;

        # entering this shell accepts the Android SDK license
        devShells.android =
          let
            androidPkgs = import nixpkgs {
              inherit system;
              config = {
                android_sdk.accept_license = true;
                allowUnfree = true;
              };
            };
            androidComposition = androidPkgs.androidenv.composeAndroidPackages {
              platformVersions = [ "34" ];
              buildToolsVersions = [ "34.0.0" ];
              includeNDK = true;
              includeEmulator = true;
              includeSystemImages = true;
              systemImageTypes = [ "google_apis" ];
              abiVersions = [ "x86_64" ];
            };
            sdk = "${androidComposition.androidsdk}/libexec/android-sdk";
          in
          pkgs.mkShell {
            name = "goluwa3-android";
            buildInputs = with pkgs; [
              androidComposition.androidsdk
              jdk17
              cmake
              ninja
              python3
              git
              zip
            ];
            ANDROID_HOME = sdk;
            ANDROID_SDK_ROOT = sdk;
            ANDROID_NDK_ROOT = "${sdk}/ndk-bundle";
          };
      }
    );
}
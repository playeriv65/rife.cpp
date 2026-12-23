// Bench.java starts bench.cpp with this
#include <jni.h>
#include <unistd.h>

#include <cstdio>
#include <string>
#include <vector>

int bench(int argc, char** argv);  // its main

extern "C" JNIEXPORT void JNICALL Java_rifecpp_bench_Bench_run(JNIEnv* env, jclass, jstring folder, jobjectArray options) {
  const auto text = [&](jstring s) {
    const char* c = env->GetStringUTFChars(s, nullptr);
    std::string t = c;
    env->ReleaseStringUTFChars(s, c);
    return t;
  };
  if (chdir(text(folder).c_str()) || !std::freopen("bench.log", "w", stdout) || !std::freopen("bench.log", "a", stderr)) return;
  setvbuf(stdout, nullptr, _IOLBF, 0);
  std::vector<std::string> words = {"bench", "model.gguf", "clip.bin"};
  for (int i = 0; i < env->GetArrayLength(options); ++i) words.push_back(text(static_cast<jstring>(env->GetObjectArrayElement(options, i))));
  std::vector<char*> argv;
  for (std::string& w : words) argv.push_back(w.data());
  std::printf("{\"end\": %d}\n", bench(static_cast<int>(argv.size()), argv.data()));
}

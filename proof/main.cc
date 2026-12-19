#include <CoreFoundation/CoreFoundation.h>
#include <pthread.h>
#include <iostream>
int main() {
  std::cout << (pthread_self() != nullptr) << CFStringGetLength(CFSTR("abc")) << "\n";
}

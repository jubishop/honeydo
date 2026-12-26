import AVFoundation
import HoneydoKit
import PhotosUI
import SwiftUI

// The task's photo in its form, with a menu that takes, picks, or removes it. The form opens the
// camera and library with `photoSources`.
struct TaskPhotoSection: View {
  let model: TaskFormModel
  @Environment(TaskPhotos.self) private var photos

  var body: some View {
    Section {
      if let photo = model.photo { TaskPhotoView(photo: photo) }
      Menu {
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
          Button("Take Photo", systemImage: "camera", action: takePhoto)
        }
        Button("Choose Photo", systemImage: "photo.on.rectangle", action: choosePhoto)
        if model.photo != nil {
          Button("Remove Photo", systemImage: "trash", role: .destructive) { model.removePhoto() }
        }
      } label: {
        HStack {
          Text(model.photo == nil ? "Add Photo" : "Change Photo")
          Spacer()
          if model.isOpeningPhoto { ProgressView() }
        }
        .contentShape(.rect)
      }
      .disabled(model.isOpeningPhoto)
    }
  }

  private func takePhoto() {
    endEditing()
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .denied, .restricted:
      model.failure = "Honeydo can't use the camera. Allow it in the Settings app, under Privacy."
    default:
      // The system asks for permission the first time.
      model.photoSource = .camera
    }
  }

  private func choosePhoto() {
    endEditing()
    if let sample = photos.samplePicture {
      Task { await model.openPhoto { sample } }
    } else {
      model.photoSource = .library
    }
  }
}

extension View {
  // Opens the camera or library for the form's photo.
  func photoSources(_ model: TaskFormModel) -> some View {
    modifier(PhotoSources(model: model))
  }
}

private struct PhotoSources: ViewModifier {
  let model: TaskFormModel
  @State private var picked: PhotosPickerItem?

  func body(content: Content) -> some View {
    content
      .photosPicker(isPresented: shows(.library), selection: $picked, matching: .images)
      .onChange(of: picked) { _, item in
        guard let item else { return }
        picked = nil
        Task { await model.openPhoto { try await item.loadTransferable(type: Data.self) } }
      }
      .fullScreenCover(isPresented: shows(.camera)) {
        CameraView { picture in
          model.photoSource = nil
          guard let picture else { return }
          Task { await model.openPhoto { picture } }
        }
        .ignoresSafeArea()
      }
  }

  private func shows(_ source: TaskFormModel.PhotoSource) -> Binding<Bool> {
    Binding(
      get: { model.photoSource == source },
      set: { shown in if !shown, model.photoSource == source { model.photoSource = nil } }
    )
  }
}

// The system's camera, which returns the picture taken, or nil when the person cancels.
private struct CameraView: UIViewControllerRepresentable {
  let onFinish: (Data?) -> Void

  func makeUIViewController(context: Context) -> UIImagePickerController {
    let picker = UIImagePickerController()
    picker.sourceType = .camera
    picker.delegate = context.coordinator
    return picker
  }

  func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

  func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

  final class Coordinator: NSObject, UIImagePickerControllerDelegate,
    UINavigationControllerDelegate
  {
    private let onFinish: (Data?) -> Void

    init(onFinish: @escaping (Data?) -> Void) {
      self.onFinish = onFinish
    }

    func imagePickerController(
      _ picker: UIImagePickerController,
      didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
    ) {
      let picture = info[.originalImage] as? UIImage
      // Empty data when the camera gives no picture, which the form says it couldn't open.
      onFinish(picture?.jpegData(compressionQuality: 0.95) ?? Data())
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
      onFinish(nil)
    }
  }
}

// A task's photo, all of it, which a tap shows full screen.
struct TaskPhotoView: View {
  let photo: TaskPhoto
  @State private var isFullScreen = false

  var body: some View {
    Button {
      endEditing()
      isFullScreen = true
    } label: {
      LoadedPhoto(photo: photo, size: .full) { image in
        Image(decorative: image, scale: 1)
          .resizable()
          .scaledToFit()
      }
      .frame(maxHeight: 240)
      .clipShape(.rect(cornerRadius: 12))
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Photo")
    .accessibilityHint("Shows it full screen.")
    .frame(maxWidth: .infinity)
    .fullScreenCover(isPresented: $isFullScreen) { FullScreenPhoto(photo: photo) }
  }
}

// A task's photo filling a small square beside its title.
struct TaskPhotoThumbnail: View {
  let photo: TaskPhoto

  var body: some View {
    LoadedPhoto(photo: photo, size: .thumbnail) { image in
      Image(decorative: image, scale: 1)
        .resizable()
        .scaledToFill()
    }
    .frame(width: 44, height: 44)
    .clipShape(.rect(cornerRadius: 8))
  }
}

// The photo on black, which pinching or a double tap zooms.
private struct FullScreenPhoto: View {
  let photo: TaskPhoto
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      LoadedPhoto(photo: photo, size: .full, placeholder: .black) { ZoomablePhoto(image: $0) }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(edges: .bottom)
        .background(.black)
        .navigationTitle("Photo")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Close", systemImage: "xmark", role: .close) { dismiss() }
          }
        }
        .toolbarBackground(.black, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }
  }
}

// Decodes a photo at the size it shows, with a plain color in its place until then.
private struct LoadedPhoto<Content: View>: View {
  let photo: TaskPhoto
  let size: TaskPhotos.Size
  var placeholder = Color(uiColor: .secondarySystemFill)
  @ViewBuilder let content: (CGImage) -> Content
  @Environment(TaskPhotos.self) private var photos
  @State private var loaded: (photo: TaskPhoto, image: CGImage)?

  var body: some View {
    Group {
      if let image {
        // A changed photo starts over, rather than keep the last one's zoom.
        content(image).id(photo)
      } else {
        placeholder
      }
    }
    .task(id: photo) {
      guard let image = await photos.load(photo, size) else { return }
      loaded = (photo, image)
    }
  }

  private var image: CGImage? {
    if let loaded, loaded.photo == photo { return loaded.image }
    return photos.image(of: photo, size)
  }
}

private struct ZoomablePhoto: UIViewRepresentable {
  let image: CGImage

  func makeUIView(context: Context) -> ZoomView { ZoomView(image) }

  func updateUIView(_ view: ZoomView, context: Context) {}
}

// SwiftUI's own gestures can't zoom about the fingers and scroll at once, as UIKit's scroll view does.
private final class ZoomView: UIScrollView, UIScrollViewDelegate {
  private let photo: UIImageView

  init(_ image: CGImage) {
    photo = UIImageView(image: UIImage(cgImage: image))
    super.init(frame: .zero)
    photo.contentMode = .scaleAspectFit
    addSubview(photo)
    delegate = self
    maximumZoomScale = 5
    contentInsetAdjustmentBehavior = .never
    showsHorizontalScrollIndicator = false
    showsVerticalScrollIndicator = false
    let doubleTap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom(_:)))
    doubleTap.numberOfTapsRequired = 2
    addGestureRecognizer(doubleTap)
    isAccessibilityElement = true
    accessibilityLabel = "Photo"
    accessibilityTraits = [.image, .supportsZoom]
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("Only code makes this view") }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard zoomScale == 1, photo.frame.size != bounds.size else { return }
    photo.frame = CGRect(origin: .zero, size: bounds.size)
    contentSize = bounds.size
  }

  func viewForZooming(in scrollView: UIScrollView) -> UIView? { photo }

  @objc private func toggleZoom(_ tap: UITapGestureRecognizer) {
    if zoomScale > 1 {
      setZoomScale(1, animated: true)
    } else {
      zoom(to: 2.5, around: tap.location(in: photo))
    }
  }

  private func zoom(to scale: CGFloat, around center: CGPoint) {
    let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
    let origin = CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
    zoom(to: CGRect(origin: origin, size: size), animated: true)
  }

  override var accessibilityValue: String? {
    get { "Zoomed to \(Int((zoomScale * 100).rounded())) percent" }
    set {}
  }

  override func accessibilityZoomIn(at point: CGPoint) -> Bool { stepZoom(by: 1.5) }

  override func accessibilityZoomOut(at point: CGPoint) -> Bool { stepZoom(by: 1 / 1.5) }

  private func stepZoom(by factor: CGFloat) -> Bool {
    setZoomScale(min(max(zoomScale * factor, 1), maximumZoomScale), animated: true)
    return true
  }
}

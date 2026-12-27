import SwiftUI
import UniformTypeIdentifiers

// The system capture UI returns the accepted still directly to our delegate.
// A retake stays in the picker and cancellation never creates an attachment.
struct DraftCamera: UIViewControllerRepresentable {
    let completion: (Result<UIImage,AppError>?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(completion) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.image.identifier]
        picker.cameraCaptureMode = .photo
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController,context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let completion: (Result<UIImage,AppError>?) -> Void
        init(_ completion: @escaping (Result<UIImage,AppError>?) -> Void) { self.completion = completion }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            completion(nil)
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey:Any]) {
            guard let image = info[.originalImage] as? UIImage else {
                completion(.failure(AppError("读取照片失败，请重新拍照。")))
                return
            }
            completion(.success(image))
        }
    }

    // Render upright pixels into a fresh in-memory image to omit camera metadata.
    nonisolated static func attachment(_ image: UIImage) throws -> PayloadFile {
        let size = image.size
        guard size.width > 0, size.height > 0 else { throw AppError("无法读取拍摄的照片。") }
        let scale = min(image.scale,1536 / max(size.width,size.height))
        let rect = CGRect(x:0,y:0,width:max(1,(size.width * scale).rounded()),
                          height:max(1,(size.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size:rect.size,format:format)
        let data = renderer.jpegData(withCompressionQuality:0.78) { _ in image.draw(in:rect) }
        guard !data.isEmpty, data.count < 3_145_728 else { throw AppError("照片过大，请重新拍照。") }
        return PayloadFile(name:"拍照.jpg",jpeg:data)
    }
}
